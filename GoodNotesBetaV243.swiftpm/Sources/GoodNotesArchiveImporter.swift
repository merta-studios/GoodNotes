import Compression
import CoreGraphics
import Foundation
import UIKit

// MARK: - V242 (#4/#6) / V243: Original-.goodnotes-Archiv → GoodNotes Advanced
//
// Original-GoodNotes-Dateien (`.goodnotes`, Schema 35 in der Beispieldatei)
// sind Deflate-ZIP-Archive mit protobuf-artigen Index- und Such-Blöben:
//   schema.pb                 -> Protobuf-Schema-Version
//   index.events.pb           -> Seitenreihenfolge (f54) + Hintergrund-Größen (f2)
//   index.notes.pb            -> Seiten-UUIDs (Fallback-Reihenfolge)
//   notes/<UUID>              -> Strich-/Objekt-Daten der Seite (Record-Stream)
//   search/<UUID>             -> getippte Texte + Wortboxes + OCR-Kandidaten
//   attachments/<UUID>        -> eingebettete PDFs / JPEGs (Hintergründe, Bilder)
//   thumbnail.jpg             -> Vorschaubild
//
// V243-Vollständigkeit („kompletter Import ist kaputt"):
//   * Seitenreihenfolge + Seitengröße JE SEITE aus index.events.pb
//     (f54-Sortierschlüssel → Hintergrund-UUID → f8 bereits in Canvas-Einheiten)
//     statt fester 720×1021,62-Referenz.
//   * Handschrift: Apple-LZ4-Stroke-Blobs (bv41 … bv4$) der `tpl`-Container
//     dekodieren (pressure alt/neu, uniform, pencil) und als echte InkStroke-
//     Pfade importieren — vorher blieb Handschrift überall unsichtbar.
//   * Vektorformen (Rechteck/Dreieck/Kreis/Linien, f9-Geometrie) und
//     Konnektoren (f20/f21-Punkte) als drawShape-Objekte.
//   * Bildobjekte (kind 1: Frame f2 + Anhang f4) an ihrer echten Position.
//   * Hintergrund-PDF/JPEG der Seite als Seiten-Vorlage (importierte Seite),
//     damit Papierfarbe/Druck mitkommt; sonst Vorlage nach Seitenaspekt.
//   * Getippte Texte: f3/f4 PAR INDIZEN gepaart (nicht gefilterte zip()),
//     weil leere Einträge in anderen Dateien die Paare verschoben („Text
//     falsch rum"); Schriftgröße exakt 0,936 (Canvas-Einheit → ref-pt).
//
// Dieser Importer liest das ZIP selbst (kein externer ZIP-Reader nötig),
// dekodiert die standard-Protobuf-Suchblöcke (Texte, Wortboxes, OCR-Rechte)
// und baut daraus echte `NotebookPage`s mit editierbaren Textfeldern,
// Handschrift, Formen und Bildobjekten, wie sie `GodNotesAdvancedFile` /
// unsere App verwendet.

private struct GNZIPEntry {
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

private struct GNZIPReader {
    let data: Data
    let entries: [String: GNZIPEntry]

    init?(data: Data) {
        self.data = data
        guard let eocd = Self.findEOCD(in: data) else { return nil }
        let total = Int(data.uInt16(at: eocd + 10))
        let cdSize = Int(data.uInt32(at: eocd + 12))
        let cdOffset = Int(data.uInt32(at: eocd + 16))
        guard cdOffset >= 0, cdOffset <= data.count, cdSize >= 0,
              cdOffset + cdSize <= data.count else { return nil }
        var map: [String: GNZIPEntry] = [:]
        var p = cdOffset
        for _ in 0..<total {
            guard p + 46 <= data.count, data.uInt32(at: p) == 0x02014b50 else { break }
            let method = data.uInt16(at: p + 10)
            let compSize = Int(data.uInt32(at: p + 20))
            let uncompSize = Int(data.uInt32(at: p + 24))
            let nameLen = Int(data.uInt16(at: p + 28))
            let extraLen = Int(data.uInt16(at: p + 30))
            let commentLen = Int(data.uInt16(at: p + 32))
            let localOffset = Int(data.uInt32(at: p + 42))
            let nameStart = p + 46
            guard nameStart + nameLen <= data.count else { break }
            if let name = String(data: data[nameStart..<(nameStart + nameLen)], encoding: .utf8) {
                map[name] = GNZIPEntry(name: name, method: method,
                                       compressedSize: compSize, uncompressedSize: uncompSize,
                                       localHeaderOffset: localOffset)
            }
            p = nameStart + nameLen + extraLen + commentLen
        }
        self.entries = map
    }

    private static func findEOCD(in data: Data) -> Int? {
        let limit = min(data.count, 65557)
        let start = data.count - limit
        for i in stride(from: data.count - 22, through: start, by: -1) {
            if data.uInt32(at: i) == 0x06054b50 { return i }
        }
        return nil
    }

    func extract(_ name: String) -> Data? {
        guard let entry = entries[name] else { return nil }
        let off = entry.localHeaderOffset
        guard off + 30 <= data.count, data.uInt32(at: off) == 0x04034b50 else { return nil }
        let nameLen = Int(data.uInt16(at: off + 26))
        let extraLen = Int(data.uInt16(at: off + 28))
        let start = off + 30 + nameLen + extraLen
        guard start + entry.compressedSize <= data.count else { return nil }
        let compressed = data[start..<(start + entry.compressedSize)]
        if entry.method == 0 { return Data(compressed) }
        guard entry.method == 8 else { return nil }
        let capacity = max(entry.uncompressedSize, 1)
        var output = [UInt8](repeating: 0, count: capacity)
        // Apple `COMPRESSION_ZLIB` ist rohes DEFLATE (RFC 1951, ohne Zlib-Rahmen) —
        // genau das, was ZIP-Einträge mit Methode 8 enthalten.
        func inflate(_ src: Data) -> Int {
            src.withUnsafeBytes { s in
                output.withUnsafeMutableBytes { d in
                    compression_decode_buffer(d.baseAddress!.assumingMemoryBound(to: UInt8.self), d.count,
                                              s.baseAddress!.assumingMemoryBound(to: UInt8.self), s.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
        }
        let decoded = inflate(compressed)
        if decoded > 0 { return Data(output[0..<decoded]) }
        // Fallback für Einträge mit 2-Byte-Zlib-Kopf vor dem DEFLATE-Strom.
        if compressed.count > 6, compressed[compressed.startIndex] == 0x78 {
            output = [UInt8](repeating: 0, count: capacity)
            let stripped = compressed[(compressed.startIndex + 2)..<(compressed.endIndex - 4)]
            let retry = inflate(Data(stripped))
            if retry > 0 { return Data(output[0..<retry]) }
        }
        return nil
    }
}

private extension Data {
    /// Byte-weises Little-Endian-Lesen (kein ausrichtungsabhängiges `load`,
    /// da ZIP-Header an beliebigen Offsets liegen können).
    func uInt16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        return UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }
    func uInt32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
}

// MARK: - Minimaler, fehlertoleranter Protobuf-Reader

private enum GNWireValue {
    case varint(UInt64)
    case fixed32(UInt32)
    case fixed64(UInt64)
    case bytes(Data)
    case groupStart
    case groupEnd
}

private struct GNField {
    let number: Int
    let value: GNWireValue
}

private struct GNProtobuf {
    static func readVarint(_ bytes: [UInt8], _ offset: inout Int) -> UInt64? {
        var value: UInt64 = 0
        var shift = 0
        while offset < bytes.count, shift < 70 {
            let b = bytes[offset]
            offset += 1
            value |= UInt64(b & 0x7f) << shift
            if b & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }

    /// Liest Top-Level-Felder; bei unbekanntem/abgeschnittenem Rest wird
    /// sauber abgebrochen statt den ganzen Block zu verwerfen.
    static func fields(_ data: Data) -> [GNField] {
        let bytes = [UInt8](data)
        var offset = 0
        var result: [GNField] = []
        while offset < bytes.count {
            guard let key = readVarint(bytes, &offset), key > 0 else { break }
            let number = Int(key >> 3)
            let wire = Int(key & 7)
            guard number > 0 else { break }
            switch wire {
            case 0:
                guard let v = readVarint(bytes, &offset) else { return result }
                result.append(GNField(number: number, value: .varint(v)))
            case 1:
                guard offset + 8 <= bytes.count else { return result }
                var v: UInt64 = 0
                for k in 0..<8 { v |= UInt64(bytes[offset + k]) << (8 * k) }
                offset += 8
                result.append(GNField(number: number, value: .fixed64(v)))
            case 2:
                guard let len = readVarint(bytes, &offset),
                      len <= UInt64(bytes.count - offset) else { return result }
                let sub = Data(bytes[offset..<(offset + Int(len))])
                offset += Int(len)
                result.append(GNField(number: number, value: .bytes(sub)))
            case 3:
                result.append(GNField(number: number, value: .groupStart))
            case 4:
                result.append(GNField(number: number, value: .groupEnd))
            case 5:
                guard offset + 4 <= bytes.count else { return result }
                var v: UInt32 = 0
                for k in 0..<4 { v |= UInt32(bytes[offset + k]) << (8 * k) }
                offset += 4
                result.append(GNField(number: number, value: .fixed32(v)))
            default:
                return result
            }
        }
        return result
    }

    static func float32(_ value: GNWireValue) -> CGFloat? {
        switch value {
        case .fixed32(let bits): return CGFloat(Float(bitPattern: bits))
        case .fixed64(let bits): return CGFloat(Float(bitPattern: UInt32(truncatingIfNeeded: bits)))
        default: return nil
        }
    }

    static func string(_ value: GNWireValue) -> String? {
        guard case .bytes(let data) = value else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func bytes(_ value: GNWireValue) -> Data? {
        guard case .bytes(let data) = value else { return nil }
        return data
    }
}

// MARK: - Öffentlicher Importer

enum GoodNotesArchiveImporter {
    /// Original-GoodNotes-Canvas-Einheit → Millimeter: PDF-Punkt × 6/11
    /// (A5-Canvas 760,24 Einheiten = 414,68 pt = 146,3 mm → 0,19242 mm/Einheit).
    private static let canvasUnitMM: CGFloat = 6.0 / 11.0 * 25.4 / 72.0
    private static let uuidPattern = try! NSRegularExpression(
        pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

    /// Reine Erkennung für das Import-Fenster: gültiges ZIP + Seiten-UUIDs?
    static func pageCount(in data: Data) -> Int? {
        guard let zip = GNZIPReader(data: data),
              zip.entries["schema.pb"] != nil || zip.entries["index.notes.pb"] != nil else {
            return nil
        }
        let ids = pageUUIDs(in: zip)
        return ids.isEmpty ? nil : max(1, ids.count)
    }

    static func pageCount(at url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return pageCount(in: data)
    }

    /// Wandelt ein Original-`.goodnotes`-Archiv in echte App-Seiten um.
    static func pages(from url: URL,
                      progress: ((Float, String) -> Void)? = nil,
                      isCancelled: (() -> Bool)? = nil) -> [NotebookPage] {
        guard let data = try? Data(contentsOf: url),
              let zip = GNZIPReader(data: data) else { return [] }
        return pages(in: zip, progress: progress, isCancelled: isCancelled)
    }

    /// Erster eingebetteter Bildanhang (ehem. „Als Bild einfügen“ — der
    /// Import-Button dafür wurde V243 entfernt; die Funktion bleibt als
    /// Fallback erhalten).
    static func firstAttachmentImage(from url: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: url),
              let zip = GNZIPReader(data: data) else { return nil }
        for (name, _) in zip.entries where name.hasPrefix("attachments/") {
            if let imgData = zip.extract(name), let img = UIImage(data: imgData) { return img }
        }
        return nil
    }

    /// Liefert direkt ein `GodNotesAdvancedFile` (für „GoodNotes Advanced“-Konvertierung).
    static func advancedFile(from url: URL) -> GodNotesAdvancedFile? {
        let pages = pages(from: url)
        guard !pages.isEmpty else { return nil }
        return GodNotesAdvancedFile(pages: pages)
    }

    // MARK: - Seiten-Metadaten (index.events.pb: f54 Reihenfolge, f2 Hintergründe)

    private struct GNPageMeta {
        /// Tatsächliche UUID des `notes/<UUID>`-Mitglieds; Revisions-ID und
        /// Groß-/Kleinschreibung werden beim Auflösen normalisiert.
        let notesFile: String
        let sortKey: String
        /// Layer-ID, nicht die Papier-/Attachment-ID.
        let backgroundID: String?
    }

    private struct GNRegister {
        let value: Data
        let version: UInt64
    }

    private struct GNBackground {
        let size: CGSize
        let attachmentUUID: String?
        /// Zero-based page within a multi-page background PDF.
        let paperPage: Int
    }

    /// Länge-präfixierter Protobuf-Record-Stream (`notes/`, `index.*.pb`).
    private static func recordStream(_ data: Data) -> [Data] {
        var records: [Data] = []
        let bytes = [UInt8](data)
        var off = 0
        while off < bytes.count {
            guard let len = GNProtobuf.readVarint(bytes, &off),
                  len <= UInt64(bytes.count - off) else { break }
            records.append(Data(bytes[off..<(off + Int(len))]))
            off += Int(len)
        }
        return records
    }

    private static func uuidByAddingOne(_ uuid: String) -> String? {
        let hex = uuid.replacingOccurrences(of: "-", with: "")
        guard hex.count == 32, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(16)
        var idx = hex.startIndex
        for _ in 0..<16 {
            let next = hex.index(idx, offsetBy: 2)
            bytes.append(UInt8(hex[idx..<next], radix: 16) ?? 0)
            idx = next
        }
        for i in stride(from: 15, through: 0, by: -1) {
            let (sum, overflow) = bytes[i].addingReportingOverflow(1)
            bytes[i] = sum
            if !overflow { break }
        }
        let h = bytes.map { String(format: "%02X", $0) }.joined()
        return "\(h.prefix(8))-\(h.dropFirst(8).prefix(4))-\(h.dropFirst(12).prefix(4))-" +
               "\(h.dropFirst(16).prefix(4))-\(h.dropFirst(20))"
    }

    /// Canonical, case-insensitive UUID identity without punctuation.  Event
    /// logs and member names use the same UUID with different letter case;
    /// comparing only a prefix is not safe when incrementing the UUID carries.
    private static func uuidKey(_ uuid: String) -> String? {
        let hex = uuid.replacingOccurrences(of: "-", with: "").uppercased()
        guard hex.count == 32, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    /// Resolve the actual `notes/` member without relying on UUID letter case.
    /// The returned value is the member's UUID portion, ready for the existing
    /// `zip.extract("notes/" + notesFile)` call sites.
    private static func notesFileID(in zip: GNZIPReader, for uuid: String) -> String? {
        guard let wanted = uuidKey(uuid) else { return nil }
        for name in zip.entries.keys where name.hasPrefix("notes/") {
            let id = String(name.dropFirst("notes/".count))
            if uuidKey(id) == wanted { return id }
        }
        return nil
    }

    /// GoodNotes revision records can use a different final UUID revision from
    /// the `notes/` member.  The reference reader compares the first 32
    /// characters (the UUID through its revision suffix), while object IDs
    /// elsewhere in this importer must continue to use the full UUID identity.
    private static func pageRevisionKey(_ uuid: String) -> String? {
        guard isUUIDString(uuid) else { return nil }
        return String(uuid.prefix(32)).uppercased()
    }

    private static func attachmentData(in zip: GNZIPReader, for uuid: String) -> Data? {
        guard let wanted = uuidKey(uuid) else { return zip.extract("attachments/" + uuid) }
        for name in zip.entries.keys where name.hasPrefix("attachments/") {
            let id = String(name.dropFirst("attachments/".count))
            if uuidKey(id) == wanted { return zip.extract(name) }
        }
        return zip.extract("attachments/" + uuid)
    }

    private static func notesFileIDByRevision(in zip: GNZIPReader, for uuid: String) -> String? {
        guard let wanted = pageRevisionKey(uuid) else { return nil }
        var matches: [String] = []
        for name in zip.entries.keys where name.hasPrefix("notes/") {
            let id = String(name.dropFirst("notes/".count))
            if pageRevisionKey(id) == wanted { matches.append(id) }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Resolve an event page identity to a real notes member.  Event records
    /// normally contain the member UUID minus one; prefer that candidate before
    /// the exact ID, then use the reference's revision-prefix fallback only
    /// when it identifies exactly one member.
    private static func resolveEventNotesFile(in zip: GNZIPReader, for uuid: String,
                                               indexed: [String]) -> String? {
        let added = uuidByAddingOne(uuid)
        for candidate in [added, uuid].compactMap({ $0 }) {
            let wanted = uuidKey(candidate)
            if let match = indexed.first(where: { uuidKey($0) == wanted }) { return match }
            if let match = notesFileID(in: zip, for: candidate) { return match }
        }
        if let match = notesFileIDByRevision(in: zip, for: uuid) { return match }
        guard let wanted = pageRevisionKey(uuid) else { return nil }
        let matches = indexed.filter { pageRevisionKey($0) == wanted }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func firstStringField(_ data: Data) -> String? {
        for f in GNProtobuf.fields(data) where f.number == 1 {
            if let s = GNProtobuf.string(f.value) { return s }
        }
        return nil
    }

    private static func uuidField(_ data: Data, number: Int) -> String? {
        for field in GNProtobuf.fields(data) where field.number == number {
            guard let value = GNProtobuf.string(field.value), isUUIDString(value) else { continue }
            return value.uppercased()
        }
        return nil
    }

    /// Page properties are versioned registers: f1 contains the new value and
    /// f2.f1 contains its version.  The greatest version wins; equal versions
    /// use the later event, just as the GoodNotes event log does.
    private static func register(_ data: Data?) -> GNRegister? {
        guard let data else { return nil }
        var value: Data?
        var version: UInt64 = 0
        for field in GNProtobuf.fields(data) {
            if field.number == 1, value == nil, let bytes = GNProtobuf.bytes(field.value) {
                value = bytes
            } else if field.number == 2 {
                if case .varint(let direct) = field.value {
                    version = direct
                } else if let nested = GNProtobuf.bytes(field.value) {
                    for vf in GNProtobuf.fields(nested) {
                        guard vf.number == 1, case .varint(let nestedVersion) = vf.value else { continue }
                        version = nestedVersion
                    }
                }
            }
        }
        guard let value, !value.isEmpty else { return nil }
        return GNRegister(value: value, version: version)
    }

    private static func registerText(_ register: GNRegister) -> String? {
        if let text = String(data: register.value, encoding: .utf8), !text.isEmpty {
            return text
        }
        return firstStringField(register.value)
    }

    private static func assignRegister(_ registers: inout [String: GNRegister],
                                       page: String, data: Data?) {
        guard let next = register(data) else { return }
        if let current = registers[page], next.version < current.version { return }
        registers[page] = next
    }

    private static func pageMetas(in zip: GNZIPReader) -> [GNPageMeta] {
        let indexed = pageUUIDs(in: zip)
        var created: [String] = []
        var layers: [String: GNRegister] = [:]
        var positions: [String: GNRegister] = [:]
        var deleted: Set<String> = []
        var events: [Data] = []
        if let data = zip.extract("index.events.pb") { events = recordStream(data) }

        for rec in events {
            let fs = GNProtobuf.fields(rec)
            for field in fs {
                guard field.number == 56, let content = GNProtobuf.bytes(field.value) else { continue }
                // f56.f1 and f56.f2 can identify different objects in the same
                // event.  In the inspected archives f56.f2 is the page whose
                // notes member was deleted; the unrelated top-level record ID
                // is not a page UUID.  Resolve that target to the actual member
                // before marking it deleted, including revision-suffix changes.
                guard let page = uuidField(content, number: 2),
                      let resolved = resolveEventNotesFile(in: zip, for: page, indexed: indexed),
                      let key = uuidKey(resolved) else { continue }
                deleted.insert(key)
            }
        }
        for rec in events {
            let fs = GNProtobuf.fields(rec)
            for operation in [54, 3, 55] {
                for field in fs {
                    guard field.number == operation,
                          let content = GNProtobuf.bytes(field.value),
                          let pageUUID = uuidField(content, number: 2),
                          let page = resolveEventNotesFile(in: zip, for: pageUUID, indexed: indexed),
                          let pageKey = uuidKey(page) else { continue }
                    if operation == 54,
                       !created.contains(where: { uuidKey($0) == pageKey }) {
                        created.append(page)
                    }
                    if operation == 54 || operation == 3 {
                        assignRegister(&layers, page: pageKey,
                                       data: GNProtobuf.fields(content).first(where: { $0.number == 3 })
                                        .flatMap { GNProtobuf.bytes($0.value) })
                    }
                    if operation == 54 {
                        assignRegister(&positions, page: pageKey,
                                       data: GNProtobuf.fields(content).first(where: { $0.number == 4 })
                                        .flatMap { GNProtobuf.bytes($0.value) })
                    } else if operation == 55 {
                        assignRegister(&positions, page: pageKey,
                                       data: GNProtobuf.fields(content).first(where: { $0.number == 3 })
                                        .flatMap { GNProtobuf.bytes($0.value) })
                    }
                }
            }
        }

        var metas: [GNPageMeta] = []
        for page in created {
            guard let pageKey = uuidKey(page), !deleted.contains(pageKey) else { continue }
            // `created` now contains the resolved notes-member ID, not the
            // event's revision UUID.  This keeps f54/f55/f56 and the notes
            // index on one identity even when their final UUID characters differ.
            let resolved = notesFileID(in: zip, for: page) ?? page
            let sortKey = positions[pageKey].flatMap { registerText($0) } ?? ""
            let backgroundID = layers[pageKey].flatMap { registerText($0) }
            metas.append(GNPageMeta(notesFile: resolved, sortKey: sortKey,
                                    backgroundID: backgroundID))
        }
        if metas.contains(where: { !$0.sortKey.isEmpty }) {
            metas = metas.enumerated().sorted { lhs, rhs in
                if lhs.element.sortKey != rhs.element.sortKey {
                    return lhs.element.sortKey < rhs.element.sortKey
                }
                return lhs.offset < rhs.offset
            }.map { $0.element }
        }

        // Keep live pages which have no event record, but never resurrect a
        // page deleted by f56.  Event pages retain their display-order sort.
        var seen = Set(metas.map { uuidKey($0.notesFile) ?? $0.notesFile.uppercased() })
        for id in indexed {
            let key = uuidKey(id) ?? id.uppercased()
            guard !deleted.contains(key), !seen.contains(key) else { continue }
            metas.append(GNPageMeta(notesFile: id, sortKey: "", backgroundID: nil))
            seen.insert(key)
        }
        return metas
    }

    private static func backgrounds(in zip: GNZIPReader) -> [String: GNBackground] {
        guard let events = zip.extract("index.events.pb") else { return [:] }
        let records = recordStream(events)
        // A layer can have an internal paper UUID which differs from the
        // attachment filename.  f6.f2 records that mapping explicitly.
        var paperAttachments: [String: String] = [:]
        for rec in records {
            let fs = GNProtobuf.fields(rec)
            guard let paper = fs.first(where: { $0.number == 1 })
                    .flatMap({ GNProtobuf.string($0.value) }),
                  let contentField = fs.first(where: { $0.number == 6 }),
                  let content = GNProtobuf.bytes(contentField.value),
                  let attachment = uuidField(content, number: 2) else { continue }
            paperAttachments[paper.uppercased()] = attachment
        }

        var map: [String: GNBackground] = [:]
        for rec in records {
            let fs = GNProtobuf.fields(rec)
            guard let layer = fs.first(where: { $0.number == 1 })
                    .flatMap({ GNProtobuf.string($0.value) }),
                  let body = fs.first(where: { $0.number == 2 }),
                  let content = GNProtobuf.bytes(body.value) else { continue }
            let layerID = layer.uppercased()
            var paperID: String?
            var size: CGSize?
            var paperPage = 0
            for field in GNProtobuf.fields(content) {
                switch field.number {
                case 4:
                    paperID = uuidField(content, number: 4) ?? paperID
                case 5:
                    // Paper page is stored 1-based in the layer metadata.
                    if case .varint(let page) = field.value, page > 0 {
                        paperPage = Int(clamping: page - 1)
                    }
                case 8:
                    if let data = GNProtobuf.bytes(field.value) {
                        var w: CGFloat = 0, h: CGFloat = 0
                        for sizeField in GNProtobuf.fields(data) {
                            if let value = GNProtobuf.float32(sizeField.value) {
                                if sizeField.number == 1 { w = value }
                                else if sizeField.number == 2 { h = value }
                            }
                        }
                        if w > 1, h > 1 { size = CGSize(width: w, height: h) }
                    }
                default: break
                }
            }
            guard let size else { continue }
            let attachment = paperID.flatMap { paperAttachments[$0.uppercased()] ?? $0 }
            map[layerID] = GNBackground(size: size, attachmentUUID: attachment,
                                        paperPage: paperPage)
        }
        return map
    }

    private static func pageUUIDs(in zip: GNZIPReader) -> [String] {
        guard let index = zip.extract("index.notes.pb") else {
            return zip.entries.keys
                .filter { $0.hasPrefix("notes/") && $0.count > "notes/".count }
                .map { String($0.dropFirst("notes/".count)) }
                .sorted()
        }
        // index.notes.pb is a binary protobuf stream, not ASCII text.  Decode
        // it lossily for UUID scanning, then resolve each full UUID against
        // the actual member name (including letter case).
        let text = String(decoding: index, as: UTF8.self)
        let ns = text as NSString
        var ids: [String] = []
        for match in uuidPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let id = ns.substring(with: match.range)
            // The event/index identity and the notes member can differ by the
            // GoodNotes revision digit.  Resolve both identities, but only to
            // a real member; never manufacture a notes/<UUID+1> path.
            let candidates = [id, uuidByAddingOne(id)].compactMap { $0 }
            let resolved = candidates.compactMap({ notesFileID(in: zip, for: $0) }).first
                ?? notesFileIDByRevision(in: zip, for: id)
            guard let resolved else { continue }
            let key = uuidKey(resolved) ?? resolved.uppercased()
            if !ids.contains(where: { (uuidKey($0) ?? $0.uppercased()) == key }) {
                ids.append(resolved)
            }
        }
        return ids
    }

    // MARK: - Seiten-Erzeugung

    private static func pages(in zip: GNZIPReader,
                              progress: ((Float, String) -> Void)?,
                              isCancelled: (() -> Bool)?) -> [NotebookPage] {
        let metas = pageMetas(in: zip)
        guard !metas.isEmpty else { return [] }
        let bgs = backgrounds(in: zip)
        var result: [NotebookPage] = []
        for (idx, meta) in metas.enumerated() {
            if isCancelled?() == true { return [] }
            progress?(Float(idx) / Float(metas.count), "Seite \(idx + 1) von \(metas.count)…")
            let bg = meta.backgroundID.flatMap { id -> GNBackground? in
                if let exact = bgs[id] { return exact }
                return bgs[id.uppercased()]
            }
            // The layer's f8 size is already expressed in GoodNotes canvas
            // units (for example 760.235 × 1077 for an A5 page).  The PDF
            // MediaBox has different units; multiplying f8 by 11/6 here would
            // displace every object and make the imported page far too large.
            let canvas = bg?.size ?? CGSize(width: 760.24, height: 1077.0)
            var strokes: [InkStroke] = []
            if let content = zip.extract("notes/" + meta.notesFile) {
                strokes.append(contentsOf: objectStrokes(from: content, canvas: canvas, zip: zip))
            }
            // Text is owned by the page objects (kind 8/21).  The search index
            // also contains OCR candidates for handwriting; importing those as
            // text would paint a second, fake layer over the original ink.
            let template = templateFor(background: bg, canvas: canvas, zip: zip)
            result.append(NotebookPage(strokes: strokes, template: template))
        }
        progress?(1, "Fertig")
        return result
    }

    // MARK: - Seiten-Vorlage (Hintergrund-PDF/JPEG oder Aspekt-Fallback)

    private static func templateFor(background: GNBackground?,
                                    canvas: CGSize,
                                    zip: GNZIPReader) -> PageTemplateDescriptor {
        if let attach = background?.attachmentUUID,
           let data = attachmentData(in: zip, for: attach), !data.isEmpty {
            if data.count > 5, data.prefix(5) == Data("%PDF".utf8) {
                if let rendered = renderPDFPageImage(data, pageIndex: background?.paperPage ?? 0) {
                    let desc = PageTemplateDescriptor.importedPDFPage(
                        mediaBoxPoints: rendered.mediaBox, image: rendered.image)
                    if let aid = desc.importedImageID {
                        DocumentLibraryStore.shared.persistAssetAndWait(rendered.image, id: aid)
                    }
                    return desc
                }
            } else if let img = UIImage(data: data) {
                let mm = CGSize(width: Double(canvas.width) * Double(canvasUnitMM),
                                height: Double(canvas.height) * Double(canvasUnitMM))
                let desc = PageTemplateDescriptor.importedImage(image: img, physicalMillimeters: mm)
                if let aid = desc.importedImageID {
                    DocumentLibraryStore.shared.persistAssetAndWait(img, id: aid)
                }
                return desc
            }
        }
        // Kein Hintergrund vorhanden: Standardvorlage nach Seitenaspekt.
        let aspect = canvas.height / max(1, canvas.width)
        if abs(aspect - 210.0 / 148.0) < 0.02 {
            return .standard(size: .a5, pattern: .blank)
        }
        if abs(aspect - 148.0 / 105.0) < 0.02 {
            return .standard(size: .a6, pattern: .blank)
        }
        return .standard(size: .custom, pattern: .blank,
                         customWidthMM: Double(canvas.width) * Double(canvasUnitMM),
                         customHeightMM: Double(canvas.height) * Double(canvasUnitMM))
    }

    /// Rendert eine PDF-Seite (nullbasiert wie `GNBackground.paperPage`).
    private static func renderPDFPageImage(_ data: Data, pageIndex: Int = 0)
        -> (image: UIImage, mediaBox: CGSize)? {
        guard let provider = CGDataProvider(data: data as CFData),
              let doc = CGPDFDocument(provider), doc.numberOfPages > 0,
              pageIndex >= 0, pageIndex < doc.numberOfPages,
              let pdfPage = doc.page(at: pageIndex + 1) else { return nil }
        var box = pdfPage.getBoxRect(.mediaBox)
        let rot = ((pdfPage.rotationAngle % 360) + 360) % 360
        if rot == 90 || rot == 270 {
            box = CGRect(x: 0, y: 0, width: box.height, height: box.width)
        }
        guard box.width > 1, box.height > 1 else { return nil }
        let maxSide: CGFloat = 3400
        let scale = min(12.0, maxSide / max(box.width, box.height))
        let pxSize = CGSize(width: max(64, ceil(box.width * scale)),
                            height: max(64, ceil(box.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: pxSize, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: pxSize))
            let rawCrop = pdfPage.getBoxRect(.cropBox)
            let srcBox = (rawCrop.width > 1 && rawCrop.height > 1)
                ? rawCrop : pdfPage.getBoxRect(.mediaBox)
            let rotW = max(1, (rot == 90 || rot == 270) ? srcBox.height : srcBox.width)
            let rotH = max(1, (rot == 90 || rot == 270) ? srcBox.width : srcBox.height)
            let drawScale = min(pxSize.width / rotW, pxSize.height / rotH)
            cg.saveGState()
            cg.translateBy(x: pxSize.width * 0.5, y: pxSize.height * 0.5)
            cg.scaleBy(x: drawScale, y: -drawScale)
            if rot != 0 {
                cg.rotate(by: -CGFloat(rot) * .pi / 180.0)
            }
            cg.translateBy(x: -srcBox.midX, y: -srcBox.midY)
            cg.interpolationQuality = .high
            cg.drawPDFPage(pdfPage)
            cg.restoreGState()
        }
        return (rendered, box.size)
    }

    // MARK: - Objekt-Records der Seite (Striche, Formen, Konnektoren, Bilder)

    private struct GNObjectRecord {
        let id: String
        let kind: Int
        let content: Data
        /// Header fields are retained for z-order, parent links and attachment
        /// resolution.  They are empty for a body without a matching header.
        let header: [GNField]
    }

    /// The notes member is an object log, not a flat list of independent
    /// records.  Every body record is preceded by a header record; the header
    /// carries the deletion tombstone.  Ignoring that pairing imports deleted
    /// strokes and also mistakes header metadata for object bodies.
    private static func pageObjects(from data: Data) -> [GNObjectRecord] {
        var result: [GNObjectRecord] = []
        var headerFields: [GNField] = []
        var headerID = ""
        for rec in recordStream(data) {
            let fields = GNProtobuf.fields(rec)
            var body: GNField?
            var content: Data?
            var id = ""
            if fields.count == 1, let candidate = fields.first,
               let data = GNProtobuf.bytes(candidate.value) {
                // A body is a single kind field.  Keep even a body whose own
                // f1 UUID is absent or unreadable; the reference parser does
                // the same and can still draw its geometry when possible.
                body = candidate
                content = data
                id = objectUUID(in: data) ?? ""
            }
            if let body, let content {
                let matchingHeader = !headerID.isEmpty && !id.isEmpty &&
                    headerID.caseInsensitiveCompare(id) == .orderedSame
                let deleted = (matchingHeader && headerFields.contains(where: { field in
                    field.number == 3 && isVarint(field.value, 1)
                })) || GNProtobuf.fields(content).contains { field in
                    field.number == 14 && isVarint(field.value, 1)
                }
                if !deleted {
                    result.append(GNObjectRecord(id: id.isEmpty ? headerID : id,
                                                 kind: body.number, content: content,
                                                 header: matchingHeader ? headerFields : []))
                }
                headerFields = []
                headerID = ""
            } else {
                headerFields = fields
                headerID = fields.first { $0.number == 1 }
                    .flatMap { GNProtobuf.string($0.value) } ?? ""
            }
        }
        return result
    }

    private static func objectUUID(in data: Data) -> String? {
        for field in GNProtobuf.fields(data) where field.number == 1 {
            guard let value = GNProtobuf.string(field.value), value.count == 36 else { continue }
            return value
        }
        return nil
    }

    private static func isVarint(_ value: GNWireValue, _ expected: UInt64) -> Bool {
        guard case .varint(let actual) = value else { return false }
        return actual == expected
    }

    private static func stickyParentID(_ content: Data) -> String? {
        guard let data = bytesField(content, number: 100) else { return nil }
        // Some writers put the UUID directly in f100; others wrap it in f1.
        if let direct = String(data: data, encoding: .utf8), isUUIDString(direct) {
            return direct
        }
        for field in GNProtobuf.fields(data) where field.number == 1 {
            if let value = GNProtobuf.string(field.value), isUUIDString(value) { return value }
        }
        return nil
    }

    /// GoodNotes writes the parent relationship in both places.  The body f100
    /// is the explicit child link; header f21/f20 are the object-log metadata
    /// used by other writers.  Only links to a live kind-20 object count.
    private static func objectParentID(_ object: GNObjectRecord,
                                       noteObjectIDs: Set<String>) -> String? {
        if let body = stickyParentID(object.content)?.uppercased(),
           noteObjectIDs.contains(body) { return body }
        // f21 has priority in the reference object-log reader, followed by f20.
        for number in [21, 20] {
            for field in object.header where field.number == number {
                guard let value = GNProtobuf.string(field.value), isUUIDString(value) else { continue }
                let parent = value.uppercased()
                if noteObjectIDs.contains(parent) { return parent }
            }
        }
        return nil
    }

    /// GoodNotes stores the actual paint position in body f7.f1.f1.  The
    /// record order is an object-log order, not a z-order (and header f9 is a
    /// per-device sequence number).  Missing z values occur on images and
    /// separate fill records; images belong to the back layer.  A bound
    /// connector can share its target's z value, so paint it after the target.
    private static func orderedObjectsForPainting(_ objects: [GNObjectRecord])
        -> [GNObjectRecord] {
        objects.enumerated().sorted { lhs, rhs in
            let leftZ = objectZIndex(lhs.element) ?? -1
            let rightZ = objectZIndex(rhs.element) ?? -1
            if leftZ != rightZ { return leftZ < rightZ }
            let leftConnector = isBoundConnector(lhs.element)
            let rightConnector = isBoundConnector(rhs.element)
            if leftConnector != rightConnector { return !leftConnector }
            return lhs.offset < rhs.offset
        }.map { $0.element }
    }

    private static func objectZIndex(_ object: GNObjectRecord) -> Int? {
        guard let outer = bytesField(object.content, number: 7),
              let inner = bytesField(outer, number: 1) else { return nil }
        // Protobuf omits the default value zero; an inner z message with only
        // its random tie-breaker therefore means z = 0, not "unknown".
        guard let value = varintField(inner, number: 1) else { return 0 }
        guard value <= UInt64(Int.max) else { return nil }
        return Int(value)
    }

    private static func isBoundConnector(_ object: GNObjectRecord) -> Bool {
        guard object.kind == 22,
              let outer = bytesField(object.content, number: 7),
              let inner = bytesField(outer, number: 1),
              varintField(inner, number: 3) == 1 else { return false }
        return true
    }

    private static func stickyOrigins(_ objects: [GNObjectRecord]) -> [String: CGPoint] {
        var result: [String: CGPoint] = [:]
        for object in objects where object.kind == 20 {
            guard let placement = bytesField(object.content, number: 20),
                  let origin = pointField(placement, number: 1) else { continue }
            result[object.id.uppercased()] = origin
        }
        return result
    }

    /// Translate both the editable shape and its generated samples.  The
    /// general selection helper deliberately keeps shape/sample semantics for
    /// interactive editing; imported objects need both representations moved.
    private static func translateImportedStroke(_ stroke: InkStroke,
                                                 dx: CGFloat, dy: CGFloat) -> InkStroke {
        var moved = SelectionGeometry.translated(stroke, dx: dx, dy: dy)
        if !stroke.samples.isEmpty {
            moved.samples = stroke.samples.map { sample in
                var next = sample
                next.x = sample.x + Double(dx)
                next.y = sample.y + Double(dy)
                return next
            }
        }
        return moved
    }

    private static func objectStrokes(from data: Data,
                                      canvas: CGSize,
                                      zip: GNZIPReader) -> [InkStroke] {
        let objects = pageObjects(from: data)
        // Connector endpoints refer to objects which may occur later in the
        // topmost-first object log.  Index their placement rectangles first.
        let targets = connectorTargets(objects)
        let noteOrigins = stickyOrigins(objects)
        let noteObjectIDs = Set(objects.filter { $0.kind == 20 && !$0.id.isEmpty }
            .map { $0.id.uppercased() })
        let orderedObjects = orderedObjectsForPainting(objects)
        var strokes: [InkStroke] = []
        var objectIndices: [String: Int] = [:]
        var objectStrokeIndices: [String: [Int]] = [:]
        var fills: [GNObjectRecord] = []
        for object in orderedObjects {
            let firstNewIndex = strokes.count
            let parentObjectID = objectParentID(object, noteObjectIDs: noteObjectIDs)
            switch object.kind {
            case 7:
                strokes.append(contentsOf: inkStroke(from: object.content, canvas: canvas))
            case 22:
                if let stroke = connectorStroke(from: object.content, canvas: canvas,
                                                header: object.header, targets: targets) {
                    strokes.append(stroke)
                }
            case 1:
                if let stroke = imageStroke(from: object.content, canvas: canvas, zip: zip,
                                            header: object.header) {
                    strokes.append(stroke)
                }
            case 21:
                if let stroke = richTextStroke(from: object.content, canvas: canvas) {
                    strokes.append(stroke)
                } else if let stroke = type35ShapeStroke(from: object.content, canvas: canvas) {
                    strokes.append(stroke)
                }
            case 8:
                if let stroke = textBoxStroke(from: object.content, canvas: canvas) {
                    strokes.append(stroke)
                }
            case 9:
                fills.append(object)
            case 20:
                if let stroke = stickyNoteStroke(from: object.content, canvas: canvas,
                                                  header: object.header) {
                    strokes.append(stroke)
                }
            default:
                break
            }
            // Convert a resolved kind-7 child's local geometry to page
            // coordinates.  inkStroke/shapeStroke have already applied f6.  In
            // the inspected sticky-note children f6 is the negative parent
            // origin, so this final parent-origin addition yields the original
            // on-page TPL coordinates exactly once.  Keep this correction
            // explicitly kind-7-only: f6 is not a universal translation (kind
            // 8 uses it for RTF, and kind 9 has its own payload).  Other child
            // kinds retain their own geometry until their encoding is known.
            if object.kind == 7, let parentObjectID,
               let parentOrigin = noteOrigins[parentObjectID] {
                let dx = parentOrigin.x / max(1, canvas.width)
                let dy = parentOrigin.y / max(1, canvas.height)
                if strokes.indices.contains(firstNewIndex) {
                    for index in firstNewIndex..<strokes.count {
                        strokes[index] = translateImportedStroke(strokes[index], dx: dx, dy: dy)
                    }
                }
            }
            if strokes.count > firstNewIndex, !object.id.isEmpty {
                objectIndices[object.id.uppercased()] = firstNewIndex
                objectStrokeIndices[object.id.uppercased(), default: []].append(
                    contentsOf: firstNewIndex..<strokes.count)
            }
        }
        // Link imported note children to the note's app-model UUID.  GoodNotes
        // UUIDs identify archive records; InkStroke.id identifies the editable
        // app object and must not be confused with them.
        var noteIDs: [String: UUID] = [:]
        for object in objects where object.kind == 20 {
            guard let index = objectIndices[object.id.uppercased()], strokes.indices.contains(index),
                  strokes[index].isNote else { continue }
            noteIDs[object.id.uppercased()] = strokes[index].id
        }
        for object in objects {
            guard let parentObjectID = objectParentID(object, noteObjectIDs: noteObjectIDs),
                  let parentID = noteIDs[parentObjectID],
                  let indices = objectStrokeIndices[object.id.uppercased()] else { continue }
            for index in indices where strokes.indices.contains(index) {
                strokes[index].noteParent = parentID
            }
        }
        // Fill records are separate objects and refer to the outline by UUID.
        // Only closed outlines may receive a fill; open connectors stay open.
        for fill in fills {
            guard let target = stringField(fill.content, number: 5),
                  let index = objectIndices[target.uppercased()], strokes.indices.contains(index),
                  let colorData = bytesField(fill.content, number: 7),
                  let shape = strokes[index].shape, shape.isClosed else { continue }
            let color = strokeColor(colorData)
            let alpha = floatField(colorData, number: 4) ?? 0
            guard alpha > 0 else { continue }
            // Some fill records contain only f4 (alpha), not RGB.  In that
            // case the fill inherits the target outline colour; the record's
            // alpha must never turn the outline black or recolour it.
            let hasRGB = GNProtobuf.fields(colorData).contains {
                $0.number == 1 || $0.number == 2 || $0.number == 3
            }
            strokes[index].appearance.fillColor = hasRGB ? hexColor(color) : strokes[index].appearance.color
            strokes[index].appearance.fillOpacity = Double(max(0, min(1, alpha)))
        }
        // orderedObjectsForPainting already produced bottom-to-top paint order.
        return strokes
    }

    private static func stringField(_ data: Data, number: Int) -> String? {
        for field in GNProtobuf.fields(data) where field.number == number {
            guard let value = GNProtobuf.string(field.value) else { continue }
            return value
        }
        return nil
    }

    private static func bytesField(_ data: Data, number: Int) -> Data? {
        for field in GNProtobuf.fields(data) where field.number == number {
            guard let value = GNProtobuf.bytes(field.value) else { continue }
            return value
        }
        return nil
    }

    // MARK: - Typ-35 Text- und Form-Metadaten

    private struct GNTextAttributes {
        var color: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)
        var backgroundColor: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)?
        var family: String
        var size: CGFloat
        var weight: Int64
        var underline: Bool
        var italic: Bool
        var strike: Bool

        init() {
            color = (0, 0, 0, 1)
            backgroundColor = nil
            family = "Helvetica Neue"
            size = 24
            weight = -60
            underline = false
            italic = false
            strike = false
        }
    }

    private struct GNTextRun {
        let text: String
        let attributes: GNTextAttributes
        let alignment: TextAlignmentMode
        /// 0 = none, 1 = bullet, 2 = numbered.
        let listKind: Int
    }

    private struct GNRichText {
        let origin: CGPoint
        let contentSize: CGSize
        let top: CGFloat
        let left: CGFloat
        let bottom: CGFloat
        let right: CGFloat
        let defaults: GNTextAttributes
        let runs: [GNTextRun]
        let backgroundColor: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)?
        let backgroundAlpha: CGFloat
    }

    private static func floatField(_ data: Data, number: Int) -> CGFloat? {
        for field in GNProtobuf.fields(data) where field.number == number {
            if let value = GNProtobuf.float32(field.value) { return value }
        }
        return nil
    }

    private static func varintField(_ data: Data, number: Int) -> UInt64? {
        for field in GNProtobuf.fields(data) where field.number == number {
            if case .varint(let value) = field.value { return value }
        }
        return nil
    }

    private static func pointField(_ data: Data, number: Int) -> CGPoint? {
        guard let nested = bytesField(data, number: number) else { return nil }
        return optionalPoint(nested)
    }

    private static func textAttributes(_ data: Data?, base: GNTextAttributes) -> GNTextAttributes {
        var result = base
        guard let data else { return result }
        for field in GNProtobuf.fields(data) {
            switch field.number {
            case 1:
                if case .varint(let value) = field.value { result.strike = value != 0 }
            case 2:
                if case .varint(let value) = field.value { result.underline = value != 0 }
            case 3:
                if let nested = GNProtobuf.bytes(field.value) { result.color = strokeColor(nested) }
            case 5:
                // Character background/highlight colour (RGBA), distinct from
                // the glyph colour in f3.  It is what makes links such as
                // "Hallo" retain their translucent blue background.
                if let nested = GNProtobuf.bytes(field.value) { result.backgroundColor = strokeColor(nested) }
            case 30:
                if let family = GNProtobuf.string(field.value), !family.isEmpty {
                    result.family = family
                }
            case 40:
                if let size = GNProtobuf.float32(field.value), size > 0 {
                    result.size = size
                }
            case 50:
                if case .varint(let value) = field.value { result.italic = value != 0 }
            case 60:
                if case .varint(let value) = field.value {
                    let weight = Int64(bitPattern: value)
                    // -404 is GoodNotes' "inherit default" sentinel.
                    if weight != -404 { result.weight = weight }
                }
            default:
                break
            }
        }
        return result
    }

    private static func textAlignment(_ paragraph: Data?) -> TextAlignmentMode {
        guard let paragraph, let code = varintField(paragraph, number: 4) else { return .left }
        switch code {
        case 2: return .center
        case 3: return .right
        default: return .left
        }
    }

    private static func textListKind(_ paragraph: Data?) -> Int {
        guard let paragraph, let list = bytesField(paragraph, number: 3) else { return 0 }
        if list.isEmpty { return 1 }
        guard let style = bytesField(list, number: 1) else { return 0 }
        if style.isEmpty { return 1 }
        guard let first = GNProtobuf.fields(style).first(where: { $0.number == 1 }),
              case .varint(let value) = first.value else { return 0 }
        if value == 1 { return 2 }
        return 0
    }

    private static func decodeTextRuns(_ raw: Data, defaults: GNTextAttributes) -> [GNTextRun] {
        var result: [GNTextRun] = []
        for field in GNProtobuf.fields(raw) where field.number == 1 {
            guard let runData = GNProtobuf.bytes(field.value),
                  let text = stringField(runData, number: 1) else { continue }
            let paragraph = bytesField(runData, number: 3)
            result.append(GNTextRun(
                text: text,
                attributes: textAttributes(bytesField(runData, number: 2), base: defaults),
                alignment: textAlignment(paragraph),
                listKind: textListKind(paragraph)
            ))
        }
        return result
    }

    private static func decodeRichText(from content: Data) -> GNRichText? {
        guard let placement = bytesField(content, number: 20),
              let origin = pointField(placement, number: 1),
              let textData = bytesField(content, number: 32),
              let container = bytesField(textData, number: 1),
              let blob = bytesField(container, number: 2) else { return nil }
        let raw: Data
        if blob.count >= 4, blob.prefix(4) == Data("bv41".utf8) {
            guard let decoded = appleLZ4Decode(blob) else { return nil }
            raw = decoded
        } else {
            raw = blob
        }
        var defaults = GNTextAttributes()
        if let defaultData = bytesField(textData, number: 5),
           let attributes = bytesField(defaultData, number: 1) {
            defaults = textAttributes(attributes, base: defaults)
        }
        let runs = decodeTextRuns(raw, defaults: defaults)
        guard runs.contains(where: { !$0.text.isEmpty }) else { return nil }
        let sizePoint = pointField(textData, number: 2) ?? .zero
        var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
        if let insets = bytesField(textData, number: 10) {
            for field in GNProtobuf.fields(insets) {
                guard let value = GNProtobuf.float32(field.value) else { continue }
                switch field.number {
                case 1: top = value
                case 2: left = value
                case 3: bottom = value
                case 4: right = value
                default: break
                }
            }
        }
        var backgroundColor: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)?
        var backgroundAlpha: CGFloat = 0
        if let background = bytesField(content, number: 30),
           let colorWrapper = bytesField(background, number: 1),
           let colorData = bytesField(colorWrapper, number: 1) {
            backgroundColor = strokeColor(colorData)
            // An omitted alpha on the ordinary text-box background means
            // transparent, unlike an explicitly supplied RGBA fill.
            backgroundAlpha = floatField(colorData, number: 4) ?? 0
        }
        return GNRichText(origin: origin,
                          contentSize: CGSize(width: max(0, sizePoint.x), height: max(0, sizePoint.y)),
                          top: top, left: left, bottom: bottom, right: right,
                          defaults: defaults, runs: runs,
                          backgroundColor: backgroundColor, backgroundAlpha: backgroundAlpha)
    }

    // MARK: - Apple-LZ4 („bv41“-Rahmen um einen rohen LZ4-Block)

    private static func appleLZ4Decode(_ data: Data) -> Data? {
        guard data.count > 16,
              data[data.startIndex] == 0x62, data[data.startIndex + 1] == 0x76,
              data[data.startIndex + 2] == 0x34, data[data.startIndex + 3] == 0x31,
              data[data.endIndex - 4] == 0x62, data[data.endIndex - 3] == 0x76,
              data[data.endIndex - 2] == 0x34, data[data.endIndex - 1] == 0x24 else { return nil }
        let unc = Int(data.uInt32(at: data.startIndex + 4))
        let comp = Int(data.uInt32(at: data.startIndex + 8))
        guard unc > 0, comp > 0, data.startIndex + 12 + comp <= data.endIndex else { return nil }
        let src = [UInt8](data[(data.startIndex + 12)..<(data.startIndex + 12 + comp)])
        var out = [UInt8]()
        out.reserveCapacity(unc)
        var i = 0
        while i < src.count {
            let token = src[i]
            i += 1
            var lit = Int(token >> 4)
            if lit == 15 {
                while i < src.count {
                    let b = src[i]; i += 1; lit += Int(b)
                    if b != 255 { break }
                }
            }
            guard i + lit <= src.count else { return nil }
            out.append(contentsOf: src[i..<(i + lit)])
            i += lit
            if i >= src.count { break }
            guard i + 1 < src.count else { return nil }
            let offset = Int(src[i]) | (Int(src[i + 1]) << 8)
            i += 2
            guard offset > 0, offset <= out.count else { return nil }
            var ml = Int(token & 15) + 4
            if (token & 15) == 15 {
                while i < src.count {
                    let b = src[i]; i += 1; ml += Int(b)
                    if b != 255 { break }
                }
            }
            var start = out.count - offset
            for _ in 0..<ml {
                out.append(out[start])
                start += 1
            }
        }
        guard out.count == unc else { return nil }
        return Data(out)
    }

    // MARK: - tpl-Container (selbstbeschreibende Stroke-Templates)

    private indirect enum GNTplType {
        case word          // 'v' = UInt16
        case float         // 'u' / 'f' = Float32
        case array(GNTplType)
        case strukt([GNTplType])
    }

    private enum GNTplValue {
        case w(UInt16)
        case f(CGFloat)
        case list([GNTplValue])
        case tup([GNTplValue])

        var floatValue: CGFloat? {
            if case .f(let v) = self { return v }
            if case .w(let v) = self { return CGFloat(v) }
            return nil
        }
        var floatValueOrZero: CGFloat { floatValue ?? 0 }
        var uintValue: UInt16 {
            if case .w(let v) = self { return v }
            // Defensive: nie aus negativem/überlaufendem Float trapen.
            if case .f(let v) = self, v > 0 { return UInt16(min(v, 65535)) }
            return 0
        }
        var list: [GNTplValue] {
            if case .list(let v) = self { return v }
            return []
        }
        var tuple: [GNTplValue] {
            if case .tup(let v) = self { return v }
            return []
        }
    }

    private static func parseTplSignature(_ sig: Substring, _ i: inout Int) -> [GNTplType]? {
        var out: [GNTplType] = []
        while i < sig.count {
            let c = sig[sig.index(sig.startIndex, offsetBy: i)]
            switch c {
            case "A", "S":
                guard i + 1 < sig.count,
                      sig[sig.index(sig.startIndex, offsetBy: i + 1)] == "(" else { return nil }
                i += 2
                guard let sub = parseTplSignature(sig, &i), !sub.isEmpty else { return nil }
                out.append(c == "A" ? .array(sub[0]) : .strukt(sub))
            case ")":
                i += 1
                return out
            case "v":
                out.append(.word); i += 1
            case "u", "f":
                out.append(.float); i += 1
            default:
                return nil
            }
        }
        return out
    }

    private static func readTplValues(_ bytes: [UInt8], _ off: inout Int,
                                      _ types: [GNTplType]) -> [GNTplValue]? {
        var vals: [GNTplValue] = []
        for type in types {
            switch type {
            case .strukt(let sub):
                guard let v = readTplValues(bytes, &off, sub) else { return nil }
                vals.append(.tup(v))
            case .array(let sub):
                guard off + 4 <= bytes.count else { return nil }
                let n = Int(bytes[off]) | (Int(bytes[off + 1]) << 8)
                    | (Int(bytes[off + 2]) << 16) | (Int(bytes[off + 3]) << 24)
                off += 4
                guard n >= 0, n < 1 << 24 else { return nil }
                var arr: [GNTplValue] = []
                arr.reserveCapacity(min(n, 4096))
                for _ in 0..<n {
                    guard let v = readTplValues(bytes, &off, [sub]), let first = v.first else {
                        return nil
                    }
                    arr.append(first)
                }
                vals.append(.list(arr))
            case .word:
                guard off + 2 <= bytes.count else { return nil }
                let v = UInt16(bytes[off]) | (UInt16(bytes[off + 1]) << 8)
                off += 2
                vals.append(.w(v))
            case .float:
                guard off + 4 <= bytes.count else { return nil }
                var bits: UInt32 = 0
                for k in 0..<4 { bits |= UInt32(bytes[off + k]) << (8 * k) }
                off += 4
                vals.append(.f(CGFloat(Float(bitPattern: bits))))
            }
        }
        return vals
    }

    private struct GNInkPaths {
        let kind: String                     // "pressure" | "uniform" | "pencil"
        let paths: [[(x: CGFloat, y: CGFloat, w: CGFloat)]]
    }

    /// Dekodiert einen entpackten `tpl`-Blob; nil = kein Pfad (Bare-Style-Template
    /// einer Vektorform) oder defektes Layout.
    private static func decodeInk(_ raw: Data) -> GNInkPaths? {
        let bytes = [UInt8](raw)
        guard bytes.count > 9, bytes[0] == 0x74, bytes[1] == 0x70,
              bytes[2] == 0x6C, bytes[3] == 0 else { return nil }
        guard let sigEnd = (8..<bytes.count).first(where: { bytes[$0] == 0 }) else { return nil }
        guard let sig = String(data: Data(bytes[8..<sigEnd]), encoding: .ascii) else { return nil }
        let sigSub = Substring(sig)
        var si = 0
        guard let types = parseTplSignature(sigSub, &si) else { return nil }
        var off = sigEnd + 1
        guard let vals = readTplValues(bytes, &off, types), off == bytes.count else { return nil }

        if sig.hasPrefix("vA(v)A(u)A(u)") {
            guard vals.count > 3 else { return nil }
            return pressureInk(flags: vals[1].list, start: vals[2].list,
                              seg: vals[3].list, defaultR: nil)
        } else if sig.hasPrefix("vuA(v)A(u)A(u)") {
            guard vals.count > 4 else { return nil }
            return pressureInk(flags: vals[2].list, start: vals[3].list,
                              seg: vals[4].list, defaultR: vals[1].floatValue)
        } else if sig.hasPrefix("vuA(v)A(S(uu))A(S(uuuu))") {
            guard vals.count > 4 else { return nil }
            return uniformInk(vals: vals)
        } else if sig.hasPrefix("vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))") {
            guard vals.count > 4 else { return nil }
            return pencilInk(vals: vals)
        }
        return nil
    }

    /// Mittelpunkt-quadratische Glättung: jedes Control-Punkt-Paar erzeugt eine
    /// quadratische Bézier-Kurve (6 Stufen) zum Mittelpunkt — exakt wie goodparse.
    private static let quadSteps = 6

    private static func assemblePaths(flags: [GNTplValue],
                                      moves: [(x: CGFloat, y: CGFloat, w: CGFloat)],
                                      quads: [((x: CGFloat, y: CGFloat, w: CGFloat),
                                               (x: CGFloat, y: CGFloat, w: CGFloat))])
    -> [[(x: CGFloat, y: CGFloat, w: CGFloat)]]? {
        var paths: [[(x: CGFloat, y: CGFloat, w: CGFloat)]] = []
        var mi = 0, qi = 0
        for flagVal in flags {
            let flag = Int(flagVal.uintValue)
            guard flag <= 7 else { return nil }
            if flag & 1 == 0 {
                guard mi < moves.count else { return nil }
                paths.append([moves[mi]])
                mi += 1
            } else {
                guard qi < quads.count, !paths.isEmpty else { return nil }
                let (c, e) = quads[qi]
                qi += 1
                let p0 = paths[paths.count - 1][paths[paths.count - 1].count - 1]
                for s in 1...quadSteps {
                    let t = CGFloat(s) / CGFloat(quadSteps)
                    let a = (1 - t) * (1 - t), b = 2 * (1 - t) * t, d = t * t
                    paths[paths.count - 1].append(
                        (x: a * p0.x + b * c.x + d * e.x,
                         y: a * p0.y + b * c.y + d * e.y,
                         w: a * p0.w + b * c.w + d * e.w))
                }
            }
        }
        return paths.filter { !$0.isEmpty }
    }

    private static func pressureInk(flags: [GNTplValue], start: [GNTplValue],
                                    seg: [GNTplValue], defaultR: CGFloat?) -> GNInkPaths? {
        let newer = defaultR != nil
        var moves: [(x: CGFloat, y: CGFloat, w: CGFloat)] = []
        var quads: [((x: CGFloat, y: CGFloat, w: CGFloat),
                     (x: CGFloat, y: CGFloat, w: CGFloat))] = []
        var si = 0, gi = 0
        let startF = start.map { $0.floatValueOrZero }
        let segF = seg.map { $0.floatValueOrZero }
        for flagVal in flags {
            let flag = Int(flagVal.uintValue)
            guard flag <= 7 else { return nil }
            let extra = flag & 4 != 0
            let own = !newer || flag & 2 != 0
            if flag & 1 == 0 {
                let x: CGFloat, y: CGFloat, r: CGFloat
                if newer {
                    guard si + (own ? 3 : 2) <= startF.count else { return nil }
                    x = startF[si]; y = startF[si + 1]
                    r = own ? startF[si + 2] : (defaultR ?? 0)
                } else {
                    guard si + 3 <= startF.count else { return nil }
                    x = startF[si]; y = startF[si + 1]; r = startF[si + 2]
                }
                moves.append((x, y, 2 * r))
                si += (own ? 3 : 2) + (extra ? 1 : 0)
            } else {
                let need = newer ? (own ? 6 : 4) : 6
                guard gi + need <= segF.count else { return nil }
                let cx: CGFloat, cy: CGFloat, cr: CGFloat
                let ex: CGFloat, ey: CGFloat, er: CGFloat
                if !newer {
                    cx = segF[gi]; cy = segF[gi + 1]; cr = segF[gi + 2]
                    ex = segF[gi + 3]; ey = segF[gi + 4]; er = segF[gi + 5]
                } else if own {
                    cx = segF[gi]; cy = segF[gi + 1]
                    ex = segF[gi + 2]; ey = segF[gi + 3]
                    cr = segF[gi + 4]; er = segF[gi + 5]
                } else {
                    cx = segF[gi]; cy = segF[gi + 1]
                    ex = segF[gi + 2]; ey = segF[gi + 3]
                    cr = defaultR ?? 0; er = cr
                }
                quads.append(((cx, cy, 2 * cr), (ex, ey, 2 * er)))
                gi += (own ? 6 : 4) + (extra ? 3 : 0)
            }
        }
        guard si == startF.count, gi == segF.count else { return nil }
        guard let paths = assemblePaths(flags: flags, moves: moves, quads: quads),
              !paths.isEmpty else { return nil }
        return GNInkPaths(kind: "pressure", paths: paths)
    }

    private static func uniformInk(vals: [GNTplValue]) -> GNInkPaths? {
        let w = (vals[1].floatValueOrZero) * (11.0 / 12.0)
        var moves: [(x: CGFloat, y: CGFloat, w: CGFloat)] = []
        for pt in vals[3].list {
            let t = pt.tuple
            guard t.count >= 2 else { return nil }
            moves.append((t[0].floatValueOrZero, t[1].floatValueOrZero, w))
        }
        var quads: [((x: CGFloat, y: CGFloat, w: CGFloat),
                     (x: CGFloat, y: CGFloat, w: CGFloat))] = []
        for seg in vals[4].list {
            let t = seg.tuple
            guard t.count >= 4 else { return nil }
            let cx = t[0].floatValueOrZero, cy = t[1].floatValueOrZero
            let ex = t[2].floatValueOrZero, ey = t[3].floatValueOrZero
            quads.append(((cx, cy, w), (ex, ey, w)))
        }
        guard let paths = assemblePaths(flags: vals[2].list, moves: moves, quads: quads),
              !paths.isEmpty else { return nil }
        return GNInkPaths(kind: "uniform", paths: paths)
    }

    private static func pencilInk(vals: [GNTplValue]) -> GNInkPaths? {
        let w = (vals[1].floatValueOrZero) * (11.0 / 12.0)
        let minAlt: CGFloat = 0.51
        let tilt: CGFloat = 1.27
        func pt(_ t: [GNTplValue]) -> (x: CGFloat, y: CGFloat, w: CGFloat)? {
            guard t.count >= 5 else { return nil }
            let x = t[0].floatValueOrZero, y = t[1].floatValueOrZero
            let alt = t[3].floatValueOrZero
            let clamped = min(max(alt, minAlt), .pi / 2)
            let cot = 1 / tan(clamped)
            return (x, y, w * (1 + tilt * (cot * cot - 1.0 / 3.0)))
        }
        var moves: [(x: CGFloat, y: CGFloat, w: CGFloat)] = []
        for s in vals[3].list {
            guard let p = pt(s.tuple) else { return nil }
            moves.append(p)
        }
        var quads: [((x: CGFloat, y: CGFloat, w: CGFloat),
                     (x: CGFloat, y: CGFloat, w: CGFloat))] = []
        for s in vals[4].list {
            let t = s.tuple
            // S(11) = Wort + Control(x,y,azi,alt,pr) + End(x,y,azi,alt,pr).
            guard t.count >= 11,
                  let c = pt(Array(t[1...5])),
                  let e = pt(Array(t[6...10])) else { return nil }
            quads.append((c, e))
        }
        guard let paths = assemblePaths(flags: vals[2].list, moves: moves, quads: quads),
              !paths.isEmpty else { return nil }
        return GNInkPaths(kind: "pencil", paths: paths)
    }

    // MARK: - Farbe (f4: RGBA-Float32, fehlende Kanäle = 0, Alpha-Default 1)

    private static func strokeColor(_ data: Data) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        for f in GNProtobuf.fields(data) {
            guard let v = GNProtobuf.float32(f.value) else { continue }
            switch f.number {
            case 1: r = v
            case 2: g = v
            case 3: b = v
            case 4: a = v
            default: break
            }
        }
        return (r, g, b, a)
    }

    private static func hexColor(_ c: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)) -> String {
        func byte(_ v: CGFloat) -> Int { Int(max(0, min(255, round(v * 255)))) }
        return String(format: "%02X%02X%02X", byte(c.r), byte(c.g), byte(c.b))
    }

    // MARK: - Strich (kind 7): Apple-LZ4 + tpl → echte InkStrokes

    private static func inkStroke(from content: Data, canvas: CGSize) -> [InkStroke] {
        var color = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), a: CGFloat(1))
        var lz4: Data? = nil
        var geometry: Data? = nil
        // f6 is the ordinary translation of the stored geometry.  A resolved
        // sticky-note parent origin is applied later, once for the whole object.
        let offset = bytesField(content, number: 6).flatMap(optionalPoint) ?? .zero
        for f in GNProtobuf.fields(content) {
            switch f.number {
            case 2:
                if let d = GNProtobuf.bytes(f.value) { lz4 = d }
            case 4:
                if let d = GNProtobuf.bytes(f.value) { color = strokeColor(d) }
            case 9:
                if let d = GNProtobuf.bytes(f.value), !d.isEmpty { geometry = d }
            default:
                break
            }
        }
        // Vektorform: f9-Geometrie (Polygon/Rechteck/Ellipse + f15 Outline-Breite).
        // Der zugehörige tpl-Blob ist ein Bare-Style-Template ohne Pfad.
        if let geometry, let shapeStroke = shapeStroke(from: geometry, color: color,
                                                       canvas: canvas, offset: offset) {
            return [shapeStroke]
        }
        guard let lz4, let raw = appleLZ4Decode(lz4),
              let ink = decodeInk(raw) else { return [] }
        var totalW: CGFloat = 0
        var count = 0
        for path in ink.paths {
            for p in path { totalW += p.w; count += 1 }
        }
        guard count > 0 else { return [] }
        let avgW = totalW / CGFloat(count)
        let widthMM = Double(max(0.05, min(20, avgW * canvasUnitMM)))
        var appearance = InkAppearance(color: hexColor(color), widthMM: widthMM)
        let tool: DrawingTool
        if ink.kind == "pencil" {
            tool = .pencil
        } else if color.a < 0.999 {
            tool = .highlighter
            appearance.markerOpacity = Double(max(0.05, min(1, color.a)))
        } else {
            tool = .fineliner
        }
        var strokes: [InkStroke] = []
        for path in ink.paths {
            let samples = path.enumerated().map { i, p -> StrokeSample in
                StrokeSample(x: (p.x + offset.x) / canvas.width,
                             y: (p.y + offset.y) / canvas.height,
                             time: TimeInterval(i) * 0.016,
                             force: 1.0,
                             altitude: Double.pi / 3,
                             azimuth: 0)
            }
            strokes.append(InkStroke(tool: tool, samples: samples, appearance: appearance))
        }
        return strokes
    }

    // MARK: - Vektorform (f9): Polygon / Rechteck / Ellipse + f15 Breite

    private static func shapeStroke(from geometry: Data,
                                    color: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat),
                                    canvas: CGSize, offset: CGPoint = .zero) -> InkStroke? {
        var poly: [CGPoint] = []
        var bezier: (start: CGPoint, control: CGPoint, end: CGPoint)? = nil
        var rectangle: (center: CGPoint, size: CGSize, rotation: CGFloat)? = nil
        var ellipse: (center: CGPoint, semi: CGSize, rotation: CGFloat)? = nil
        var widthU: CGFloat? = nil
        for f in GNProtobuf.fields(geometry) {
            if f.number == 15 {
                if let v = GNProtobuf.float32(f.value) { widthU = v }
                else if case .varint(let n) = f.value { widthU = CGFloat(n) }
                continue
            }
            guard let d = GNProtobuf.bytes(f.value) else { continue }
            switch f.number {
            case 1: // polygon / polyline: f1 contains repeated f1 points
                for sf in GNProtobuf.fields(d) where sf.number == 1 {
                    guard let pd = GNProtobuf.bytes(sf.value), let p = optionalPoint(pd) else {
                        continue
                    }
                    poly.append(p)
                }
            case 2: // quadratic Bezier: start, control, end
                var points: [CGPoint] = []
                for sf in GNProtobuf.fields(d) where sf.number >= 1 && sf.number <= 3 {
                    guard let pd = GNProtobuf.bytes(sf.value), let p = optionalPoint(pd) else {
                        continue
                    }
                    points.append(p)
                }
                if points.count == 3 { bezier = (points[0], points[1], points[2]) }
            case 3, 4: // rectangle (size) or ellipse (semi-axes)
                var center = CGPoint.zero, dimensions = CGSize.zero, rotation: CGFloat = 0
                var hasCenter = false, hasDimensions = false
                for sf in GNProtobuf.fields(d) {
                    if sf.number == 3, let v = GNProtobuf.float32(sf.value) {
                        rotation = v
                    } else if let pd = GNProtobuf.bytes(sf.value), let p = optionalPoint(pd) {
                        if sf.number == 1 { center = p; hasCenter = true }
                        else if sf.number == 2 {
                            dimensions = CGSize(width: p.x, height: p.y)
                            hasDimensions = true
                        }
                    }
                }
                guard hasCenter, hasDimensions, dimensions.width > 0, dimensions.height > 0 else {
                    continue
                }
                if f.number == 3 {
                    rectangle = (center, dimensions, rotation)
                } else {
                    ellipse = (center, dimensions, rotation)
                }
            default:
                break
            }
        }
        guard !poly.isEmpty || bezier != nil || rectangle != nil || ellipse != nil else {
            return nil
        }
        // GoodNotes uses this width when a recognised shape has no f15 value.
        let widthMM = Double(max(0.05, min(20, (widthU ?? 10.3937) * canvasUnitMM)))
        var appearance = InkAppearance(color: hexColor(color), widthMM: widthMM)
        if color.a < 0.999 {
            appearance.markerOpacity = Double(max(0.05, min(1, color.a)))
        }
        let norm = { (p: CGPoint) in
            CGPoint(x: (p.x + offset.x) / canvas.width, y: (p.y + offset.y) / canvas.height)
        }
        let shape: InkShape
        if poly.count >= 2 {
            let pts = poly.map(norm)
            if poly.count == 2 {
                shape = InkShape(kind: .line, start: pts[0], end: pts[1])
            } else {
                // Closed polygons already contain their repeated first point.
                shape = InkShape(kind: .polyline, start: pts[0], end: pts[pts.count - 1],
                                 vertices: pts)
            }
        } else if let b = bezier {
            let middle = CGPoint(x: 0.25 * b.start.x + 0.5 * b.control.x + 0.25 * b.end.x,
                                 y: 0.25 * b.start.y + 0.5 * b.control.y + 0.25 * b.end.y)
            shape = InkShape(kind: .curve, start: norm(b.start), end: norm(b.end),
                             middle: norm(middle))
        } else if let r = rectangle {
            let hw = r.size.width * 0.5, hh = r.size.height * 0.5
            let ca = cos(r.rotation), sa = sin(r.rotation)
            let local = [CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh),
                         CGPoint(x: hw, y: hh), CGPoint(x: -hw, y: hh)]
            let corners = local.map { p -> CGPoint in
                norm(CGPoint(x: r.center.x + p.x * ca - p.y * sa,
                             y: r.center.y + p.x * sa + p.y * ca))
            }
            shape = InkShape(kind: .rectangle, start: corners[0], end: corners[2],
                             corners: corners)
        } else if let e = ellipse {
            // In this model `start` is the centre and `end` is centre + radii.
            let center = norm(e.center)
            let end = CGPoint(x: center.x + e.semi.width / canvas.width,
                              y: center.y + e.semi.height / canvas.height)
            shape = InkShape(kind: .ellipse, start: center, end: end, rotation: e.rotation)
        } else {
            return nil
        }
        var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape,
                               appearance: appearance)
        // Shape objects do not carry a TPL path.  Generate the editable sample
        // outline explicitly, otherwise every renderer sees an empty stroke.
        stroke.setShape(shape)
        return stroke
    }

    // MARK: - Notizzettel (kind 20)

    private static func stickyNoteStroke(from content: Data, canvas: CGSize,
                                          header: [GNField] = []) -> InkStroke? {
        guard let placement = bytesField(content, number: 20),
              let origin = pointField(placement, number: 1),
              let sizeMessage = bytesField(content, number: 21),
              let size = pointField(sizeMessage, number: 2),
              size.x > 1, size.y > 1,
              let colorData = bytesField(content, number: 30) else { return nil }
        let fill: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)
        if let nested = bytesField(colorData, number: 1) {
            fill = strokeColor(nested)
        } else {
            fill = strokeColor(colorData)
        }
        guard fill.a > 0 else { return nil }
        let norm = { (point: CGPoint) in
            CGPoint(x: point.x / max(1, canvas.width), y: point.y / max(1, canvas.height))
        }
        let shape = InkShape(kind: .rectangle,
                             start: norm(origin),
                             end: norm(CGPoint(x: origin.x + size.x, y: origin.y + size.y)))
        var appearance = InkAppearance(color: hexColor(fill), widthMM: 0.01,
                                       fillColor: hexColor(fill))
        appearance.fillOpacity = Double(max(0, min(1, fill.a)))
        appearance.hideOutline = true
        var stroke = InkStroke(tool: .fineliner, samples: [], shape: shape, appearance: appearance)
        stroke.isNote = true
        stroke.appearance.color = hexColor(fill)
        // f40 is the open flag in the GoodNotes sticky-note envelope.  The
        // body value wins; some object logs carry the same flag in the header.
        // Absent/0 is folded, exactly like the reference object reader.
        var openFlag = varintField(content, number: 40)
        if openFlag == nil {
            for field in header where field.number == 40 {
                if case .varint(let value) = field.value { openFlag = value; break }
            }
        }
        let isOpen = openFlag.map { $0 != 0 } ?? false
        // Keep the unfolded geometry so the app's fold/unfold action can
        // restore it.  Normalized height uses height/width page aspect.
        if !isOpen {
            stroke.noteOpenShape = shape
            stroke.noteCollapsed = true
            let collapsedSize = StickyNoteGeometry.collapsedPageSize(
                for: canvas.height / max(1, canvas.width))
            let collapsed = InkShape(kind: .rectangle, start: shape.start,
                                     end: CGPoint(x: shape.start.x + collapsedSize.width,
                                                  y: shape.start.y + collapsedSize.height))
            stroke.setShape(collapsed)
        } else {
            stroke.setShape(shape)
        }
        return stroke
    }

    // MARK: - Typ-35 geometrische Formen (kind 21 ohne Text-Runs)

    private static func type35ShapeStroke(from content: Data, canvas: CGSize) -> InkStroke? {
        guard let placement = bytesField(content, number: 20),
              let origin = pointField(placement, number: 1),
              let sizeMessage = bytesField(content, number: 21),
              let sizePoint = pointField(sizeMessage, number: 2),
              sizePoint.x > 1, sizePoint.y > 1,
              let geometry = bytesField(content, number: 22) else { return nil }

        let size = CGSize(width: sizePoint.x, height: sizePoint.y)
        let norm = { (point: CGPoint) in
            CGPoint(x: point.x / max(1, canvas.width), y: point.y / max(1, canvas.height))
        }
        let topLeft = norm(origin)
        let bottomRight = norm(CGPoint(x: origin.x + size.width, y: origin.y + size.height))
        var polygon: [CGPoint] = []
        var cornerRadius: CGFloat = 0
        var isEllipse = false
        var isCapsule = false

        if let polygonContainer = bytesField(geometry, number: 3) {
            // f22.f3.f1 is a sequence of normalized vertices.  Each item
            // wraps its point in another f1; omitted x/y components are zero.
            for itemField in GNProtobuf.fields(polygonContainer) where itemField.number == 1 {
                guard let item = GNProtobuf.bytes(itemField.value),
                      let pointData = bytesField(item, number: 1) else { continue }
                let x = floatField(pointData, number: 1) ?? 0
                let y = floatField(pointData, number: 2) ?? 0
                polygon.append(norm(CGPoint(x: origin.x + x * size.width,
                                            y: origin.y + y * size.height)))
                if let radius = floatField(item, number: 3) { cornerRadius = max(cornerRadius, radius) }
            }
            if polygon.count > 1, let first = polygon.first, polygon.last != first {
                polygon.append(first)
            }
        } else if bytesField(geometry, number: 2) != nil {
            isEllipse = true
        } else if let radiusData = bytesField(geometry, number: 1) {
            cornerRadius = floatField(radiusData, number: 1) ?? 0
            isCapsule = cornerRadius >= 50
        } else {
            // Do not turn an unknown/empty payload into a blanket rectangle.
            return nil
        }

        var outline = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), a: CGFloat(1))
        var width: CGFloat = 1.8189
        if let style = bytesField(content, number: 31) {
            width = floatField(style, number: 1) ?? width
            if let colorWrapper = bytesField(style, number: 3),
               let colorContainer = bytesField(colorWrapper, number: 1) {
                outline = strokeColor(colorContainer)
            }
        }
        var fillAlpha: CGFloat = 0
        var fillColor: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)?
        if let fill = bytesField(content, number: 30) {
            if let colorWrapper = bytesField(fill, number: 1),
               let colorData = bytesField(colorWrapper, number: 1) {
                // Text objects wrap their background colour one level deeper.
                fillColor = strokeColor(colorData)
                fillAlpha = floatField(colorData, number: 4) ?? 0
            } else {
                // Geometric Type-35 shapes store RGBA directly in f30.
                fillColor = strokeColor(fill)
                fillAlpha = floatField(fill, number: 4) ?? 0
            }
        }
        var appearance = InkAppearance(color: hexColor(outline),
                                       widthMM: Double(max(0.05, min(20, width * canvasUnitMM))))
        if let fillColor, fillAlpha > 0 {
            appearance.fillColor = hexColor(fillColor)
            appearance.fillOpacity = Double(max(0, min(1, fillAlpha)))
        }
        if outline.a < 0.999 { appearance.markerOpacity = Double(max(0, min(1, outline.a))) }

        let shape: InkShape
        if isEllipse {
            let center = norm(CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2))
            shape = InkShape(kind: .ellipse, start: center,
                             end: CGPoint(x: center.x + size.width / 2 / max(1, canvas.width),
                                          y: center.y + size.height / 2 / max(1, canvas.height)))
        } else if polygon.count >= 2 {
            shape = InkShape(kind: .polyline, start: polygon[0], end: polygon[polygon.count - 1],
                             vertices: polygon)
        } else {
            let rounding = isCapsule ? 1 : cornerRadius / max(1, min(size.width, size.height))
            shape = InkShape(kind: .rectangle, start: topLeft, end: bottomRight,
                             cornerRounding: max(0, min(1, rounding)))
        }
        var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape, appearance: appearance)
        stroke.setShape(shape)
        return stroke
    }

    // MARK: - Konnektor (kind 22): Punkte aus f20 (sonst f21) als Polyline

    /// Strenge Punkt-Message: f1/f32 + f2/f32. Fremd-Bytes (UUIDs) → nil.
    private static func strictPoint(_ data: Data) -> CGPoint? {
        var x: CGFloat?
        var y: CGFloat?
        for f in GNProtobuf.fields(data) {
            guard let v = GNProtobuf.float32(f.value) else { return nil }
            if f.number == 1 { x = v } else if f.number == 2 { y = v }
        }
        guard let x, let y else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// Punkt entweder direkt ({f1:x,f2:y}) oder verschachtelt ({f1: point} /
    /// {f2: point}) wie in f20.f1/f3 und f21.f5.
    private static func flexiblePoint(_ data: Data, depth: Int = 0) -> CGPoint? {
        guard depth < 6 else { return nil }
        if let p = strictPoint(data) { return p }
        for f in GNProtobuf.fields(data) {
            if let d = GNProtobuf.bytes(f.value),
               let p = flexiblePoint(d, depth: depth + 1) { return p }
        }
        return nil
    }

    private enum GNConnectorSide: Equatable {
        case left, right, top, bottom
    }

    private struct GNConnectorAnchor {
        let point: CGPoint
        let side: GNConnectorSide
        /// True when the path leaves/enters along a horizontal tangent.
        let horizontal: Bool
    }

    private struct GNConnectorCandidate {
        let source: GNConnectorAnchor
        let target: GNConnectorAnchor
        let midpointError: CGFloat
    }

    private struct GNConnectorTarget {
        let id: String
        let rect: CGRect
    }

    /// Placement rectangles are needed before the object log is painted because
    /// a connector can refer to a shape which occurs later in that log.
    private static func connectorTargets(_ objects: [GNObjectRecord])
        -> [String: GNConnectorTarget] {
        var result: [String: GNConnectorTarget] = [:]
        for object in objects {
            guard let placement = bytesField(object.content, number: 20),
                  let origin = pointField(placement, number: 1),
                  let sizeMessage = bytesField(object.content, number: 21),
                  let size = pointField(sizeMessage, number: 2),
                  size.x > 1, size.y > 1 else { continue }
            let rect = CGRect(origin: origin, size: CGSize(width: size.x, height: size.y))
            result[object.id] = GNConnectorTarget(id: object.id, rect: rect)
        }
        return result
    }

    private static func isUUIDString(_ value: String) -> Bool {
        guard value.count == 36 else { return false }
        let length = (value as NSString).length
        guard let match = uuidPattern.firstMatch(in: value,
                                                 range: NSRange(location: 0, length: length)) else {
            return false
        }
        return match.range.length == length
    }

    /// Finds the UUID in the nested endpoint attachment message.  Free
    /// connectors use points in these fields instead, and therefore return nil.
    private static func nestedUUID(_ data: Data, depth: Int = 0) -> String? {
        guard depth < 8 else { return nil }
        for field in GNProtobuf.fields(data) {
            if let value = GNProtobuf.string(field.value), isUUIDString(value) { return value }
            if let nested = GNProtobuf.bytes(field.value),
               let id = nestedUUID(nested, depth: depth + 1) { return id }
        }
        return nil
    }

    private static func connectorEndpoint(_ route: Data, number: Int)
        -> (id: String?, angle: CGFloat?) {
        guard let wrapper = bytesField(route, number: number) else { return (nil, nil) }
        var angle: CGFloat?
        for field in GNProtobuf.fields(wrapper) where field.number == 2 {
            guard let nested = GNProtobuf.bytes(field.value) else { continue }
            angle = floatField(nested, number: 2) ?? angle
        }
        return (nestedUUID(wrapper), angle)
    }

    private static func connectorMidpoint(_ route: Data) -> CGPoint? {
        for number in [2, 5] {
            if let value = bytesField(route, number: number), let point = flexiblePoint(value) {
                return point
            }
        }
        return nil
    }

    private static func sideAnchors(_ rect: CGRect) -> [GNConnectorAnchor] {
        let midX = rect.midX, midY = rect.midY
        return [
            GNConnectorAnchor(point: CGPoint(x: rect.minX, y: midY), side: .left, horizontal: true),
            GNConnectorAnchor(point: CGPoint(x: rect.maxX, y: midY), side: .right, horizontal: true),
            GNConnectorAnchor(point: CGPoint(x: midX, y: rect.minY), side: .top, horizontal: false),
            GNConnectorAnchor(point: CGPoint(x: midX, y: rect.maxY), side: .bottom, horizontal: false)
        ]
    }

    /// The stored angles use a y-up mathematical convention, while canvas y
    /// grows downwards.  Quantize them to the nearest rectangle side.
    private static func sideForAngle(_ angle: CGFloat) -> GNConnectorSide {
        let dx = cos(angle), dy = -sin(angle)
        if abs(dx) >= abs(dy) { return dx >= 0 ? .right : .left }
        return dy >= 0 ? .bottom : .top
    }

    private static func facingAnchor(_ rect: CGRect, toward other: CGRect) -> GNConnectorAnchor {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let dx = other.midX - center.x, dy = other.midY - center.y
        let anchors = sideAnchors(rect)
        if abs(dx) * rect.height >= abs(dy) * rect.width {
            return anchors.first { $0.side == (dx >= 0 ? .right : .left) }!
        }
        return anchors.first { $0.side == (dy >= 0 ? .bottom : .top) }!
    }

    private static func boundConnectorCorners(_ source: GNConnectorAnchor,
                                               _ target: GNConnectorAnchor) -> [CGPoint] {
        let a = source.point, b = target.point
        if source.horizontal && target.horizontal {
            if abs(a.y - b.y) < 0.5 { return [a, b] }
            let x = (a.x + b.x) * 0.5
            return [a, CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y), b]
        }
        if !source.horizontal && !target.horizontal {
            if abs(a.x - b.x) < 0.5 { return [a, b] }
            let y = (a.y + b.y) * 0.5
            return [a, CGPoint(x: a.x, y: y), CGPoint(x: b.x, y: y), b]
        }
        if source.horizontal {
            return [a, CGPoint(x: b.x, y: a.y), b]
        }
        return [a, CGPoint(x: a.x, y: b.y), b]
    }

    private static func connectorStroke(from content: Data, canvas: CGSize,
                                        header: [GNField], targets: [String: GNConnectorTarget])
        -> InkStroke? {
        var pts: [CGPoint] = []
        var widthU: CGFloat = 1.0 / (6.0 / 11.0)
        var color = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), a: CGFloat(1))
        func collect(_ d: Data) -> [CGPoint] {
            var out: [CGPoint] = []
            for f in GNProtobuf.fields(d) {
                guard f.number == 1 || f.number == 2 || f.number == 3 || f.number == 5,
                      let raw = GNProtobuf.bytes(f.value),
                      let p = flexiblePoint(raw) else { continue }
                // Doppelte Anker-Punkte (f5 cached f2) nicht doppelt ziehen.
                if out.contains(where: { hypot($0.x - p.x, $0.y - p.y) < 0.5 }) { continue }
                out.append(p)
            }
            return out
        }
        for f in GNProtobuf.fields(content) {
            switch f.number {
            case 20:
                if let d = GNProtobuf.bytes(f.value) {
                    let collected = collect(d)
                    if collected.count >= 2 { pts = collected }
                }
            case 21:
                if pts.count < 2, let d = GNProtobuf.bytes(f.value) {
                    let collected = collect(d)
                    if collected.count >= 2 { pts = collected }
                }
            case 32:
                if let d = GNProtobuf.bytes(f.value) {
                    for sf in GNProtobuf.fields(d) {
                        if let v = GNProtobuf.float32(sf.value), sf.number == 1 {
                            widthU = v
                        }
                        if sf.number == 3, let sub = GNProtobuf.bytes(sf.value) {
                            color = connectorColor(sub) ?? color
                        }
                    }
                }
            default:
                break
            }
        }

        // Bound connectors have UUID attachment messages instead of a free
        // point path.  Resolve both ends against the placement index built from
        // the complete object log before choosing a route.
        let route = bytesField(content, number: 21)
        let startEndpoint: (id: String?, angle: CGFloat?)
        let endEndpoint: (id: String?, angle: CGFloat?)
        if let route {
            startEndpoint = connectorEndpoint(route, number: 1)
            endEndpoint = connectorEndpoint(route, number: 3)
        } else {
            startEndpoint = (nil, nil)
            endEndpoint = (nil, nil)
        }
        func headerID(_ number: Int) -> String? {
            for field in header where field.number == number {
                guard let value = GNProtobuf.string(field.value), isUUIDString(value) else { continue }
                return value
            }
            return nil
        }
        let startID = headerID(22) ?? startEndpoint.id
        let endID = headerID(23) ?? endEndpoint.id
        var boundCorners: [CGPoint]?
        if let route, let startID, let endID,
           let sourceTarget = targets[startID], let targetTarget = targets[endID],
           startID.caseInsensitiveCompare(endID) != .orderedSame {
            let sourceRect = sourceTarget.rect, targetRect = targetTarget.rect
            let sourceFacing = facingAnchor(sourceRect, toward: targetRect)
            let targetFacing = facingAnchor(targetRect, toward: sourceRect)
            let midpoint = connectorMidpoint(route)
            var candidates: [GNConnectorCandidate] = []
            for source in sideAnchors(sourceRect) {
                for target in sideAnchors(targetRect) {
                    let error: CGFloat
                    if let midpoint {
                        let mx = (source.point.x + target.point.x) * 0.5
                        let my = (source.point.y + target.point.y) * 0.5
                        error = hypot(mx - midpoint.x, my - midpoint.y)
                    } else {
                        error = 0
                    }
                    candidates.append(GNConnectorCandidate(source: source, target: target,
                                                           midpointError: error))
                }
            }
            // Equal-sized rectangles can produce several pairs with exactly
            // the same midpoint.  Keep that small symmetric set, then use the
            // endpoint angle hints and the facing geometry to disambiguate it.
            let bestError = candidates.map(\.midpointError).min() ?? 0
            let tolerance = max(1.0, bestError * 0.05)
            let near = candidates.filter { $0.midpointError <= bestError + tolerance }
            var best: (candidate: GNConnectorCandidate, anglePenalty: Int, geometryPenalty: Int)?
            for candidate in near {
                let anglePenalty =
                    (startEndpoint.angle.map { sideForAngle($0) != candidate.source.side ? 1 : 0 } ?? 0) +
                    (endEndpoint.angle.map { sideForAngle($0) != candidate.target.side ? 1 : 0 } ?? 0)
                let geometryPenalty =
                    (candidate.source.side == sourceFacing.side ? 0 : 1) +
                    (candidate.target.side == targetFacing.side ? 0 : 1)
                let better: Bool
                if let current = best {
                    better = anglePenalty < current.anglePenalty ||
                        (anglePenalty == current.anglePenalty &&
                         geometryPenalty < current.geometryPenalty) ||
                        (anglePenalty == current.anglePenalty &&
                         geometryPenalty == current.geometryPenalty &&
                         candidate.midpointError < current.candidate.midpointError)
                } else {
                    better = true
                }
                if better {
                    best = (candidate, anglePenalty, geometryPenalty)
                }
            }
            if let best {
                boundCorners = boundConnectorCorners(best.candidate.source, best.candidate.target)
            }
        }

        let cw = max(1, canvas.width), ch = max(1, canvas.height)
        let shape: InkShape
        if let corners = boundCorners, corners.count >= 2 {
            let normalized = corners.map { CGPoint(x: $0.x / cw, y: $0.y / ch) }
            shape = InkShape(kind: .dynamicElbow,
                             start: normalized[0], end: normalized[normalized.count - 1],
                             vertices: normalized, endArrowhead: .filled)
        } else {
            guard pts.count >= 2 else { return nil }
            let normalized = pts.map { CGPoint(x: $0.x / cw, y: $0.y / ch) }
            shape = InkShape(kind: .dynamicCurve,
                             start: normalized[0], end: normalized[normalized.count - 1],
                             vertices: normalized, endArrowhead: .filled)
        }
        let widthMM = Double(max(0.05, min(20, widthU * canvasUnitMM)))
        var appearance = InkAppearance(color: hexColor(color), widthMM: widthMM)
        if color.a < 0.999 { appearance.markerOpacity = Double(max(0.05, min(1, color.a))) }
        var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape, appearance: appearance)
        stroke.setShape(shape)
        return stroke
    }

    /// Konnektor-Farbe: f32.f3.f1 = {1:R, 2:G, 3:B, 4:A} (Float32).
    private static func connectorColor(_ data: Data) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
        for f in GNProtobuf.fields(data) where f.number == 1 {
            guard let d = GNProtobuf.bytes(f.value) else { continue }
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
            var seen = false
            for sf in GNProtobuf.fields(d) {
                guard let v = GNProtobuf.float32(sf.value) else { continue }
                seen = true
                switch sf.number {
                case 1: r = v
                case 2: g = v
                case 3: b = v
                case 4: a = v
                default: break
                }
            }
            if seen { return (r, g, b, a) }
        }
        return nil
    }

    // MARK: - RTF-Textboxen (kind 8)

    private static func textBoxStroke(from content: Data, canvas: CGSize) -> InkStroke? {
        guard let matrix = bytesField(content, number: 2),
              let outerOrigin = pointField(matrix, number: 1),
              let outerSize = pointField(matrix, number: 2),
              let innerMatrix = bytesField(content, number: 3),
              let innerOrigin = pointField(innerMatrix, number: 1),
              let innerSize = pointField(innerMatrix, number: 2),
              outerSize.x > 1, outerSize.y > 1,
              let rtf = bytesField(content, number: 6),
              let attributed = try? NSAttributedString(
                data: rtf,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil) else { return nil }

        // RTF's `\\fs` values are half-points in the original 132-DPI canvas.
        // Scale the fonts once here; TextBoxData then stores reference points
        // and applies the page's display scale exactly once when rendering.
        let scaled = NSMutableAttributedString(attributedString: attributed)
        scaled.enumerateAttributes(in: NSRange(location: 0, length: scaled.length), options: []) {
            attrs, range, _ in
            guard let font = attrs[.font] as? UIFont else { return }
            let scaledFont = UIFont(descriptor: font.fontDescriptor,
                                    size: font.pointSize * canvasReferenceScale())
            scaled.addAttribute(.font, value: scaledFont, range: range)
        }

        // Cocoa RTF often contains blank padding lines around the actual text.
        // Trim the attributed string as well as its text so run offsets remain
        // valid UTF-16 ranges.
        let rawText = scaled.string
        let cleanText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return nil }
        let cleanRange = (rawText as NSString).range(of: cleanText)
        guard cleanRange.location != NSNotFound else { return nil }
        let clean = scaled.attributedSubstring(
            from: NSRange(location: cleanRange.location, length: cleanText.utf16.count))
        guard clean.length > 0,
              let font = clean.attribute(.font, at: 0, effectiveRange: nil) as? UIFont else {
            return nil
        }
        let color = clean.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
            ?? UIColor.black
        let traits = font.fontDescriptor.symbolicTraits
        var formatting = defaultFormatting()
        formatting.fontFamily = font.familyName
        formatting.fontSize = Int(max(1, font.pointSize.rounded()))
        formatting.isBold = traits.contains(.traitBold)
        formatting.isItalic = traits.contains(.traitItalic) || abs(font.fontDescriptor.matrix.c) > 0.05
        formatting.colorHex = PenPalette.hex(color)
        formatting.isUnderline = ((clean.attribute(.underlineStyle, at: 0, effectiveRange: nil)
            as? Int) ?? 0) != 0
        formatting.isStrikethrough = ((clean.attribute(.strikethroughStyle, at: 0, effectiveRange: nil)
            as? Int) ?? 0) != 0
        if let paragraph = clean.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle {
            switch paragraph.alignment {
            case .center: formatting.alignment = .center
            case .right: formatting.alignment = .right
            default: formatting.alignment = .left
            }
        }

        var data = TextBoxData(text: clean.string, formatting: formatting)
        data.syncFromAttributedText(clean, scale: 1)

        // f2 is the visible box, f3 its content rectangle.  GoodNotes uses
        // symmetric insets in the samples; average opposing sides so mildly
        // asymmetric archives still get a stable uniform app inset.
        let left = innerOrigin.x - outerOrigin.x
        let right = outerOrigin.x + outerSize.x - innerOrigin.x - innerSize.x
        let top = innerOrigin.y - outerOrigin.y
        let bottom = outerOrigin.y + outerSize.y - innerOrigin.y - innerSize.y
        let insetX = max(0, (left + right) * 0.5)
        let insetY = max(0, (top + bottom) * 0.5)
        data.formatting.insetPt = (insetX + insetY) * 0.5 * canvasReferenceScale()

        // f9 is the optional box fill.  An omitted alpha means transparent,
        // not opaque black; this distinction is visible in the default RTF
        // boxes, whose f9 contains white RGB without an alpha component.
        if let fill = bytesField(content, number: 9),
           let r = floatField(fill, number: 1), let g = floatField(fill, number: 2),
           let b = floatField(fill, number: 3), let a = floatField(fill, number: 4), a > 0 {
            data.formatting.boxStyle = TextBoxStyle(
                isNone: false,
                backgroundColorHex: hexColor((r, g, b, a)),
                borderColorHex: nil,
                backgroundTransparencyPct: Int(((1 - a) * 100).rounded()),
                borderWidthPt: 0,
                paddingPt: data.formatting.insetPt ?? 0
            )
        }

        let frame = CGRect(origin: outerOrigin,
                           size: CGSize(width: outerSize.x, height: outerSize.y))
        return TextBoxGeometry.make(rect: rectFromCanvas(frame, canvas: canvas), data: data)
    }

    // MARK: - Rich Text (kind 21 / Type 35)

    private static func canvasReferenceScale() -> CGFloat {
        // One canvas unit is canvasUnitMM; the text model's A5 reference
        // width is 720 points for 148 mm.  The ratio is page-size independent.
        return CGFloat(720) * canvasUnitMM / 148.0
    }

    private static func referenceFontSize(_ canvasSize: CGFloat) -> Int {
        Int(max(1, min(200, (canvasSize * canvasReferenceScale()).rounded())))
    }

    private static func richTextStroke(from content: Data, canvas: CGSize) -> InkStroke? {
        guard let rich = decodeRichText(from: content) else { return nil }
        guard let firstRun = rich.runs.first(where: { !$0.text.isEmpty }) else { return nil }
        let base = firstRun.attributes
        var formatting = defaultFormatting()
        formatting.colorHex = hexColor(base.color)
        formatting.fontFamily = base.family
        formatting.fontSize = referenceFontSize(base.size)
        formatting.isBold = base.weight > -60
        formatting.isItalic = base.italic
        formatting.isUnderline = base.underline
        formatting.isStrikethrough = base.strike
        formatting.alignment = firstRun.alignment
        formatting.insetPt = (rich.left + rich.right + rich.top + rich.bottom) * 0.25 * canvasReferenceScale()
        if let background = rich.backgroundColor, rich.backgroundAlpha > 0 {
            formatting.boxStyle = TextBoxStyle(
                isNone: false,
                backgroundColorHex: hexColor(background),
                borderColorHex: nil,
                backgroundTransparencyPct: Int(((1 - rich.backgroundAlpha) * 100).rounded()),
                borderWidthPt: 0,
                paddingPt: formatting.insetPt ?? 0
            )
        }

        var fullText = ""
        var styleRuns: [TextStyleRun] = []

        func makeStyleRun(location: Int, length: Int, attributes: GNTextAttributes) -> TextStyleRun? {
            var run = TextStyleRun(location: location, length: length)
            let color = hexColor(attributes.color)
            if color != formatting.colorHex { run.colorHex = color }
            if attributes.color.a < 0.999 { run.colorAlpha = attributes.color.a }
            if let background = attributes.backgroundColor, background.a > 0 {
                run.backgroundColorHex = hexColor(background)
                if background.a < 0.999 { run.backgroundColorAlpha = background.a }
            }
            if attributes.family != formatting.fontFamily { run.fontFamily = attributes.family }
            let size = referenceFontSize(attributes.size)
            if size != formatting.fontSize { run.fontSize = size }
            let bold = attributes.weight > -60
            if bold != formatting.isBold { run.isBold = bold }
            if attributes.italic != formatting.isItalic { run.isItalic = attributes.italic }
            if attributes.underline != formatting.isUnderline { run.isUnderline = attributes.underline }
            if attributes.strike != formatting.isStrikethrough { run.isStrikethrough = attributes.strike }
            return run.hasAnyOverride ? run : nil
        }

        func append(_ text: String, attributes: GNTextAttributes?) {
            guard !text.isEmpty else { return }
            let location = (fullText as NSString).length
            fullText += text
            if let attributes {
                let length = (text as NSString).length
                if let run = makeStyleRun(location: location, length: length, attributes: attributes) {
                    styleRuns.append(run)
                }
            }
        }

        var paragraphStarted = false
        var numbered = 0
        for run in rich.runs {
            let pieces = run.text.components(separatedBy: "\n")
            for index in pieces.indices {
                if index > 0 {
                    append("\n", attributes: nil)
                    paragraphStarted = false
                    continue
                }
                let piece = pieces[index]
                if piece.isEmpty { continue }
                if !paragraphStarted {
                    if run.listKind == 2 { numbered += 1 }
                    if run.listKind == 1 { append("• ", attributes: nil) }
                    if run.listKind == 2 { append("\(numbered). ", attributes: nil) }
                    paragraphStarted = true
                }
                append(piece, attributes: run.attributes)
            }
        }
        guard !fullText.isEmpty else { return nil }

        let frame = CGRect(
            x: rich.origin.x,
            y: rich.origin.y,
            width: rich.contentSize.width + rich.left + rich.right,
            height: rich.contentSize.height + rich.top + rich.bottom
        )
        guard frame.width > 1, frame.height > 1 else { return nil }
        let data = TextBoxData(text: fullText, formatting: formatting, styleRuns: styleRuns)
        return TextBoxGeometry.make(rect: rectFromCanvas(frame, canvas: canvas), data: data)
    }

    // MARK: - Bildobjekt (kind 1): Frame f2 + Anhang f4

    private static func imageStroke(from content: Data,
                                    canvas: CGSize,
                                    zip: GNZIPReader,
                                    header: [GNField] = []) -> InkStroke? {
        var frame: CGRect? = nil
        var bodyAttachments: [String] = []
        for f in GNProtobuf.fields(content) {
            switch f.number {
            case 2:
                if let d = GNProtobuf.bytes(f.value) {
                    var origin = CGPoint.zero, size = CGSize.zero
                    var hasOrigin = false
                    for sf in GNProtobuf.fields(d) {
                        if let pd = GNProtobuf.bytes(sf.value) {
                            let p = parsePoint(pd)
                            if sf.number == 1 { origin = p; hasOrigin = true }
                            else if sf.number == 2 { size = CGSize(width: p.x, height: p.y) }
                        }
                    }
                    if hasOrigin, size.width > 1, size.height > 1 {
                        frame = CGRect(origin: origin, size: size)
                    }
                }
            case 4:
                if let s = GNProtobuf.string(f.value), s.count >= 32 { bodyAttachments.append(s) }
            default:
                break
            }
        }
        // Header f7 is the derived stored-file UUID on copied images; f4 is
        // the original attachment UUID.  The body f4 is a useful fallback.
        var attachments: [String] = []
        for number in [7, 4] {
            for f in header where f.number == number {
                guard let value = GNProtobuf.string(f.value), value.count >= 32 else { continue }
                attachments.append(value)
            }
        }
        attachments.append(contentsOf: bodyAttachments)
        guard let frame else { return nil }
        var img: UIImage?
        for attachment in attachments {
            guard let data = attachmentData(in: zip, for: attachment) else { continue }
            if data.count > 5, data.prefix(5) == Data("%PDF".utf8) {
                img = renderPDFPageImage(data)?.image
            } else {
                img = UIImage(data: data)
            }
            if img != nil { break }
        }
        guard let img else { return nil }
        let registered = ImageAssetStore.shared.register(img)
        let rect = rectFromCanvas(CGRect(x: frame.origin.x, y: frame.origin.y,
                                         width: frame.width, height: frame.height),
                                  canvas: canvas)
        let tl = CGPoint(x: rect.minX, y: rect.minY)
        let tr = CGPoint(x: rect.maxX, y: rect.minY)
        let br = CGPoint(x: rect.maxX, y: rect.maxY)
        let bl = CGPoint(x: rect.minX, y: rect.maxY)
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var stroke = InkStroke(tool: .fineliner, samples: [], shape: shape,
                               isImage: true, imageAssetID: registered.id,
                               originalImageAssetID: registered.id,
                               imageCropRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        stroke.setShape(shape)
        return stroke
    }

    // MARK: Getippte Textfelder (Suchindex: f3 Texte + f4 Wortboxes)

    private struct WordBox {
        let index: Int
        let origin: CGPoint
        let size: CGSize
    }

    private static func textStrokes(from data: Data, canvas: CGSize) -> [InkStroke] {
        // V243: f3/f4 PAR INDIZEN gepaart — die Arrays sind parallel (auch die
        // leeren Einträge). Der alte zip() über GEFILTERTE Arrays verschob die
        // Paare, sobald eine Datei unterschiedlich viele Leer-Einträge hat
        // („Textfelder falsch rum“).
        var texts: [String] = []
        var blocks: [Data] = []
        for f in GNProtobuf.fields(data) {
            if f.number == 3, let d = GNProtobuf.bytes(f.value) {
                texts.append(String(data: d, encoding: .utf8) ?? "")
            } else if f.number == 4, let d = GNProtobuf.bytes(f.value) {
                blocks.append(d)
            }
        }
        var strokes: [InkStroke] = []
        let total = max(texts.count, blocks.count)
        for i in 0..<total {
            let text = i < texts.count ? texts[i] : ""
            let block = i < blocks.count ? blocks[i] : Data()
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasText = !clean.isEmpty
            let hasBlock = block.count > 2
            if !hasText && !hasBlock { continue }
            var words: [WordBox] = []
            var boundsOffset: CGPoint? = nil
            if hasBlock {
                for f in GNProtobuf.fields(block) {
                    if f.number == 2, let wbData = GNProtobuf.bytes(f.value) {
                        if let box = parseWordBox(wbData) { words.append(box) }
                    } else if f.number == 3, let bData = GNProtobuf.bytes(f.value) {
                        let bf = GNProtobuf.fields(bData)
                        let vals = bf.compactMap { GNProtobuf.float32($0.value) }
                        // (1, 1, originX, originY) — die ersten zwei Werte sind Skalierung.
                        if vals.count >= 4, abs(vals[0] - 1) < 0.01, abs(vals[1] - 1) < 0.01 {
                            boundsOffset = CGPoint(x: vals[2], y: vals[3])
                        }
                    }
                }
            }
            if hasText, words.isEmpty {
                // Text ohne Wortboxen: Standard-Box (vorheriges Verhalten).
                let boxData = TextBoxData(text: clean, formatting: defaultFormatting())
                strokes.append(TextBoxGeometry.make(
                    rect: rectFromCanvas(CGRect(x: 40, y: 40, width: 360, height: 46),
                                         canvas: canvas), data: boxData))
                continue
            }
            guard hasText, !words.isEmpty else { continue }
            let minX = words.map { $0.origin.x }.min() ?? 10
            let minY = words.map { $0.origin.y }.min() ?? 10
            let maxX = words.map { $0.origin.x + $0.size.width }.max() ?? minX + 100
            let maxH = words.map { $0.size.height }.max() ?? 25
            let inset: CGFloat = 10
            let off = boundsOffset ?? .zero
            let boxRef = CGRect(x: off.x + minX - inset,
                                y: off.y + minY - inset,
                                width: max(60, maxX - minX + inset * 2),
                                height: max(36, maxH + inset * 2))
            // V243: exakter Faktor Canvas-Einheit → ref-pt (0,1924243 mm / 0,2055556 mm).
            let fontSize = Int(max(14, min(48, round(maxH * 0.936))))
            var fmt = defaultFormatting()
            fmt.fontSize = fontSize
            let data = TextBoxData(text: clean, formatting: fmt)
            strokes.append(TextBoxGeometry.make(rect: rectFromCanvas(boxRef, canvas: canvas),
                                                data: data))
        }
        return strokes
    }

    private static func optionalPoint(_ data: Data) -> CGPoint? {
        var x: CGFloat?, y: CGFloat?
        for p in GNProtobuf.fields(data) {
            guard let v = GNProtobuf.float32(p.value) else { continue }
            if p.number == 1 { x = v } else if p.number == 2 { y = v }
        }
        guard let x, let y, x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }

    private static func parsePoint(_ data: Data) -> CGPoint {
        optionalPoint(data) ?? .zero
    }

    /// Wort-Eintrag: f1 = Wortindex, f3 = Rechteck (f1 Origin-Punkt, f2 Size-Punkt).
    private static func parseWordBox(_ data: Data) -> WordBox? {
        let fields = GNProtobuf.fields(data)
        var index = 0
        var origin = CGPoint.zero
        var size = CGSize.zero
        var hasRect = false
        for f in fields {
            switch f.number {
            case 1:
                if case .varint(let v) = f.value { index = Int(clamping: v) }
            case 3:
                if let rectData = GNProtobuf.bytes(f.value) {
                    for rf in GNProtobuf.fields(rectData) {
                        guard let pointData = GNProtobuf.bytes(rf.value) else { continue }
                        let p = parsePoint(pointData)
                        if rf.number == 1 { origin = p; hasRect = true }
                        else if rf.number == 2 { size = CGSize(width: p.x, height: p.y) }
                    }
                }
            default: break
            }
        }
        return hasRect ? WordBox(index: index, origin: origin, size: size) : nil
    }

    // MARK: OCR-Kandidaten für Handschrift (f6 Blöcke)

    private static func ocrStrokes(from data: Data, canvas: CGSize) -> [InkStroke] {
        var seen: [String: String] = [:]
        for f in GNProtobuf.fields(data) where f.number == 6 {
            guard let blob = GNProtobuf.bytes(f.value) else { continue }
            let sub = GNProtobuf.fields(blob)
            var rect: CGRect? = nil
            var candidate: String? = nil
            for sf in sub {
                if sf.number == 1, let rectData = GNProtobuf.bytes(sf.value) {
                    rect = parseOCRRect(rectData)
                } else if sf.number == 3, candidate == nil,
                          let s = GNProtobuf.string(sf.value),
                          !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    candidate = s
                }
            }
            guard let r = rect, let word = candidate, !word.isEmpty else { continue }
            // Mehrere OCR-Alternativen teilen dieselbe Box → längsten Treffer behalten.
            let key = "\(Int(r.origin.x/3))_\(Int(r.origin.y/3))_\(Int(r.width/3))_\(Int(r.height/3))"
            if let old = seen[key], old.count >= word.count { continue }
            seen[key] = word
        }
        return seen.compactMap { key, word in
            let parts = key.split(separator: "_").compactMap { Double($0) }
            guard parts.count == 4 else { return nil }
            let r = CGRect(x: parts[0] * 3, y: parts[1] * 3,
                           width: max(24, parts[2] * 3), height: max(18, parts[3] * 3))
            var fmt = defaultFormatting()
            let fontSize = Int(max(13, min(44, round(r.height * 0.58))))
            // V243: Die Box muss den Text fassen (8 pt Inset oben + 1,19 Zeilenhöhe);
            // bei sehr kleinen OCR-Boxen wächst die Box nach unten, statt dass der
            // Text unten aus der Box läuft („Text zu weit unten in der Box“).
            let minBoxRef = 8 + 1.19 * CGFloat(fontSize) + 2
            let boxCanvasHeight = max(r.height, minBoxRef / 0.94)
            fmt.fontSize = fontSize
            fmt.isItalic = true
            fmt.colorHex = "1D1B1C"
            let text = TextBoxData(text: word.trimmingCharacters(in: .whitespacesAndNewlines),
                                   formatting: fmt)
            let box = CGRect(x: r.origin.x, y: r.origin.y,
                             width: r.width, height: boxCanvasHeight)
            return TextBoxGeometry.make(rect: rectFromCanvas(box, canvas: canvas), data: text)
        }
    }

    private static func parseOCRRect(_ data: Data) -> CGRect? {
        let fields = GNProtobuf.fields(data)
        var points: [CGPoint] = []
        for f in fields where f.number == 1 || f.number == 2 {
            guard let pData = GNProtobuf.bytes(f.value) else { continue }
            var x: CGFloat = 0, y: CGFloat = 0
            for pf in GNProtobuf.fields(pData) {
                if let v = GNProtobuf.float32(pf.value) {
                    if pf.number == 1 { x = v } else if pf.number == 2 { y = v }
                }
            }
            points.append(CGPoint(x: x, y: y))
        }
        guard points.count >= 2 else { return nil }
        return CGRect(origin: points[0],
                      size: CGSize(width: max(6, abs(points[1].x)),
                                   height: max(6, abs(points[1].y))))
    }

    private static func defaultFormatting() -> TextFormatting {
        TextFormatting(colorHex: "1D1B1C", fontSize: 25, fontFamily: "Helvetica Neue")
    }

    /// Ref-Koordinaten (Canvas-Einheiten der SEITE) → normalisierte Seitenkoordinaten.
    private static func rectFromCanvas(_ ref: CGRect, canvas: CGSize) -> CGRect {
        let w = max(1, canvas.width)
        let h = max(1, canvas.height)
        return CGRect(x: max(0.01, min(0.96, ref.origin.x / w)),
                      y: max(0.01, min(0.96, ref.origin.y / h)),
                      width: max(0.03, min(0.94, ref.width / w)),
                      height: max(0.02, min(0.94, ref.height / h)))
    }
}
