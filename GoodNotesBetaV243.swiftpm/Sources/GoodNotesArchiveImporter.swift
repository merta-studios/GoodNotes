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
//     (f54-Sortierschlüssel → Hintergrund-UUID → f8-Canvas-Größe in
//     PDF-MediaBox-Einheiten ×11/6) statt fester 720×1021,62-Referenz.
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
        pattern: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}")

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
        /// UUID der `notes/<UUID>`-Datei (Seiten-UUID + 1 bei GoodNotes).
        let notesFile: String
        let sortKey: String
        let backgroundID: String?
    }

    private struct GNBackground {
        let size: CGSize
        let attachmentUUID: String?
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

    private static func firstStringField(_ data: Data) -> String? {
        for f in GNProtobuf.fields(data) where f.number == 1 {
            if let s = GNProtobuf.string(f.value) { return s }
        }
        return nil
    }

    private static func pageMetas(in zip: GNZIPReader) -> [GNPageMeta] {
        var metas: [GNPageMeta] = []
        if let events = zip.extract("index.events.pb") {
            for rec in recordStream(events) {
                let fs = GNProtobuf.fields(rec)
                guard let body = fs.first(where: { $0.number != 1 }),
                      body.number == 54, let content = GNProtobuf.bytes(body.value) else { continue }
                var pageUUID = ""
                var sortKey = ""
                var backgroundID: String? = nil
                for f in GNProtobuf.fields(content) {
                    switch f.number {
                    case 2:
                        if let s = GNProtobuf.string(f.value), s.count >= 32 { pageUUID = s }
                    case 3:
                        if let d = GNProtobuf.bytes(f.value) { backgroundID = firstStringField(d) }
                    case 4:
                        if let d = GNProtobuf.bytes(f.value), let s = firstStringField(d) { sortKey = s }
                    default: break
                    }
                }
                guard !pageUUID.isEmpty else { continue }
                // GoodNotes speichert die Seite als „Seiten-UUID + 1“ in notes/.
                let file = uuidByAddingOne(pageUUID) ?? pageUUID
                let resolved = zip.entries["notes/" + file] != nil ? file
                    : (zip.entries["notes/" + pageUUID] != nil ? pageUUID : file)
                metas.append(GNPageMeta(notesFile: resolved, sortKey: sortKey,
                                        backgroundID: backgroundID))
            }
            // Nur sortieren, wenn Sortierschlüssel existieren (leere Schlüssel
            // würden die Fallback-Reihenfolge beliebig umwürfeln).
            if metas.contains(where: { !$0.sortKey.isEmpty }) {
                metas.sort { $0.sortKey < $1.sortKey }
            }
        }
        if metas.isEmpty {
            // Fallback: Reihenfolge aus index.notes.pb (Datei-Reihenfolge).
            metas = pageUUIDs(in: zip).map {
                GNPageMeta(notesFile: $0, sortKey: "", backgroundID: nil)
            }
        }
        return metas
    }

    private static func backgrounds(in zip: GNZIPReader) -> [String: GNBackground] {
        guard let events = zip.extract("index.events.pb") else { return [:] }
        var map: [String: GNBackground] = [:]
        for rec in recordStream(events) {
            let fs = GNProtobuf.fields(rec)
            guard let body = fs.first(where: { $0.number != 1 }),
                  body.number == 2, let content = GNProtobuf.bytes(body.value) else { continue }
            var bgid = ""
            var attach: String? = nil
            var size: CGSize? = nil
            for f in GNProtobuf.fields(content) {
                switch f.number {
                case 2:
                    if let s = GNProtobuf.string(f.value), s.count >= 32 { bgid = s }
                case 4:
                    if let s = GNProtobuf.string(f.value), s.count >= 32 { attach = s }
                case 8:
                    if let d = GNProtobuf.bytes(f.value) {
                        var w: CGFloat = 0, h: CGFloat = 0
                        for sf in GNProtobuf.fields(d) {
                            if let v = GNProtobuf.float32(sf.value) {
                                if sf.number == 1 { w = v } else if sf.number == 2 { h = v }
                            }
                        }
                        if w > 1, h > 1 { size = CGSize(width: w, height: h) }
                    }
                default: break
                }
            }
            if !bgid.isEmpty, let size {
                map[bgid] = GNBackground(size: size, attachmentUUID: attach)
            }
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
        let text = String(data: index, encoding: .ascii) ?? ""
        let ns = text as NSString
        var ids: [String] = []
        for match in uuidPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let id = ns.substring(with: match.range)
            if zip.entries["notes/" + id] != nil, !ids.contains(id) { ids.append(id) }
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
            let bg = meta.backgroundID.flatMap { bgs[$0] }
            // Canvas = PDF-MediaBox × 11/6 (GoodNotes interne Seitenkoordinaten).
            let canvas = bg?.size ?? CGSize(width: 760.24, height: 1077.0)
            var strokes: [InkStroke] = []
            if let content = zip.extract("notes/" + meta.notesFile) {
                strokes.append(contentsOf: objectStrokes(from: content, canvas: canvas, zip: zip))
            }
            if let searchData = zip.extract("search/" + meta.notesFile) {
                strokes.append(contentsOf: textStrokes(from: searchData, canvas: canvas))
                strokes.append(contentsOf: ocrStrokes(from: searchData, canvas: canvas))
            }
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
           let data = zip.extract("attachments/" + attach), !data.isEmpty {
            if data.count > 5, data.prefix(5) == Data("%PDF".utf8) {
                if let rendered = renderPDFPageImage(data) {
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

    /// Rendert die ERSTE PDF-Seite (Muster wie `NotebookView.renderPDFDocumentPages`).
    private static func renderPDFPageImage(_ data: Data) -> (image: UIImage, mediaBox: CGSize)? {
        guard let provider = CGDataProvider(data: data as CFData),
              let doc = CGPDFDocument(provider), doc.numberOfPages > 0,
              let pdfPage = doc.page(at: 1) else { return nil }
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

    private static func objectStrokes(from data: Data,
                                      canvas: CGSize,
                                      zip: GNZIPReader) -> [InkStroke] {
        var strokes: [InkStroke] = []
        for rec in recordStream(data) {
            let fs = GNProtobuf.fields(rec)
            // Bildobjekt: Record besteht NUR aus f1 = {f1: UUID, f2: Frame, f4: Anhang}.
            if fs.count == 1, fs[0].number == 1, let inner = GNProtobuf.bytes(fs[0].value) {
                if inner.count != 36,
                   let stroke = imageStroke(from: inner, canvas: canvas, zip: zip) {
                    strokes.append(stroke)
                }
                continue
            }
            guard let body = fs.first(where: { $0.number != 1 }),
                  let content = GNProtobuf.bytes(body.value) else { continue }
            switch body.number {
            case 7:
                strokes.append(contentsOf: inkStroke(from: content, canvas: canvas))
            case 22:
                if let stroke = connectorStroke(from: content, canvas: canvas) {
                    strokes.append(stroke)
                }
            case 1:
                if let stroke = imageStroke(from: content, canvas: canvas, zip: zip) {
                    strokes.append(stroke)
                }
            case 9, 20:
                // kind 9 = Form-Füllung (kein Füll-Support im Renderer — Outline
                // der Form bleibt erhalten), kind 20 = GoodNotes-Kommentar-Notiz.
                break
            default:
                break
            }
        }
        return strokes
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
        if let geometry, let shapeStroke = shapeStroke(from: geometry, color: color, canvas: canvas) {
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
                StrokeSample(x: p.x / canvas.width,
                             y: p.y / canvas.height,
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
                                    canvas: CGSize) -> InkStroke? {
        var poly: [CGPoint] = []
        var ellipse: (center: CGPoint, semi: CGSize, rotation: CGFloat)? = nil
        var widthU: CGFloat? = nil
        for f in GNProtobuf.fields(geometry) {
            switch f.number {
            case 1:
                if let d = GNProtobuf.bytes(f.value) {
                    for sf in GNProtobuf.fields(d) where sf.number == 2 {
                        if let pd = GNProtobuf.bytes(sf.value) {
                            let p = parsePoint(pd)
                            poly.append(p)
                        }
                    }
                }
            case 4:
                if let d = GNProtobuf.bytes(f.value) {
                    var center = CGPoint.zero, semi = CGSize.zero
                    var rot: CGFloat = 0
                    for sf in GNProtobuf.fields(d) {
                        if let v = GNProtobuf.float32(sf.value) {
                            if sf.number == 3 { rot = v }
                        } else if let pd = GNProtobuf.bytes(sf.value) {
                            let p = parsePoint(pd)
                            if sf.number == 1 { center = p }
                            else if sf.number == 2 { semi = CGSize(width: p.x, height: p.y) }
                        }
                    }
                    if semi.width > 0, semi.height > 0 {
                        ellipse = (center, semi, rot)
                    }
                }
            case 15:
                if let v = GNProtobuf.float32(f.value) { widthU = v }
                else if case .varint(let n) = f.value { widthU = CGFloat(n) }
            default:
                break
            }
        }
        guard !poly.isEmpty || ellipse != nil else { return nil }
        let widthMM = Double(max(0.05, min(20, (widthU ?? (1.0 / (6.0 / 11.0))) * canvasUnitMM)))
        var appearance = InkAppearance(color: hexColor(color), widthMM: widthMM)
        if color.a < 0.999 {
            appearance.markerOpacity = Double(max(0.05, min(1, color.a)))
        }
        let norm = { (p: CGPoint) in CGPoint(x: p.x / canvas.width, y: p.y / canvas.height) }
        let shape: InkShape
        if poly.count >= 2 {
            let pts = poly.map(norm)
            if poly.count == 2 {
                shape = InkShape(kind: .line, start: pts[0], end: pts[1])
            } else {
                // Geschlossene Polygone enthalten den ersten Punkt schon als letzten
                // (Rechteck 5, Dreieck 4 Punkte) — als polyline exakt übernehmen.
                shape = InkShape(kind: .polyline, start: pts[0], end: pts[pts.count - 1],
                                 vertices: pts)
            }
        } else if let e = ellipse {
            let start = norm(CGPoint(x: e.center.x - e.semi.width,
                                     y: e.center.y - e.semi.height))
            let end = norm(CGPoint(x: e.center.x + e.semi.width,
                                   y: e.center.y + e.semi.height))
            shape = InkShape(kind: .ellipse, start: start, end: end, rotation: e.rotation)
        } else {
            return nil
        }
        return InkStroke(tool: .drawShape, samples: [], shape: shape, appearance: appearance)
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
    private static func flexiblePoint(_ data: Data) -> CGPoint? {
        if let p = strictPoint(data) { return p }
        for f in GNProtobuf.fields(data) {
            if let d = GNProtobuf.bytes(f.value), let p = strictPoint(d) { return p }
        }
        return nil
    }

    private static func connectorStroke(from content: Data, canvas: CGSize) -> InkStroke? {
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
        guard pts.count >= 2 else { return nil }
        let npts = pts.map { CGPoint(x: $0.x / canvas.width, y: $0.y / canvas.height) }
        let shape = InkShape(kind: .polyline, start: npts[0], end: npts[npts.count - 1],
                             vertices: npts)
        let widthMM = Double(max(0.05, min(20, widthU * canvasUnitMM)))
        var appearance = InkAppearance(color: hexColor(color), widthMM: widthMM)
        if color.a < 0.999 { appearance.markerOpacity = Double(max(0.05, min(1, color.a))) }
        return InkStroke(tool: .drawShape, samples: [], shape: shape, appearance: appearance)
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

    // MARK: - Bildobjekt (kind 1): Frame f2 + Anhang f4

    private static func imageStroke(from content: Data,
                                    canvas: CGSize,
                                    zip: GNZIPReader) -> InkStroke? {
        var frame: CGRect? = nil
        var attachment: String? = nil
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
                if let s = GNProtobuf.string(f.value), s.count >= 32 { attachment = s }
            default:
                break
            }
        }
        guard let frame, let attachment,
              let imgData = zip.extract("attachments/" + attachment),
              let img = UIImage(data: imgData) else { return nil }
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

    private static func parsePoint(_ data: Data) -> CGPoint {
        var x: CGFloat = 0, y: CGFloat = 0
        for p in GNProtobuf.fields(data) {
            if let v = GNProtobuf.float32(p.value) {
                if p.number == 1 { x = v } else if p.number == 2 { y = v }
            }
        }
        return CGPoint(x: x, y: y)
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
