import Compression
import CoreGraphics
import Foundation
import UIKit

// MARK: - V242 (#4/#6): Original-.goodnotes-Archiv → GoodNotes Advanced
//
// Original-GoodNotes-Dateien (`.goodnotes`, Schema 35 in der Beispieldatei)
// sind Deflate-ZIP-Archive mit protobuf-artigen Index- und Such-Blöben:
//   schema.pb                 -> Protobuf-Schema-Version
//   index.notes.pb            -> Seiten-UUIDs in Seitenreihenfolge
//   notes/<UUID>              -> Strich-/Objekt-Daten der Seite
//   search/<UUID>             -> getippte Texte + Wortboxes + OCR-Kandidaten
//   attachments/<UUID>        -> eingebettete PDFs / JPEGs
//   thumbnail.jpg             -> Vorschaubild
//
// Dieser Importer liest das ZIP selbst (kein externer ZIP-Reader nötig),
// dekodiert die standard-Protobuf-Suchblöcke (Texte, Wortboxes, OCR-Rechte)
// und baut daraus echte `NotebookPage`s mit editierbaren Textfeldern und
// Bildobjekten, wie sie `GodNotesAdvancedFile` / unsere App verwendet.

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
                      len <= bytes.count - offset else { return result }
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
}

// MARK: - Öffentlicher Importer

enum GoodNotesArchiveImporter {
    /// Basis für Original-GoodNotes-Seitenkoordinaten (720 pt Referenzbreite).
    private static let refWidth: CGFloat = 720
    private static let refHeight: CGFloat = 720 * (210.0 / 148.0)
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

    /// Erster eingebetteter Bildanhang (für „Als Bild einfügen“).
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

    private static func pages(in zip: GNZIPReader,
                              progress: ((Float, String) -> Void)?,
                              isCancelled: (() -> Bool)?) -> [NotebookPage] {
        let ids = pageUUIDs(in: zip)
        guard !ids.isEmpty else { return [] }
        var result: [NotebookPage] = []
        var imageAttachments: [UIImage] = []
        for (name, entry) in zip.entries where name.hasPrefix("attachments/") {
            if isCancelled?() == true { return [] }
            guard let data = zip.extract(name) else { continue }
            if let img = UIImage(data: data) { imageAttachments.append(img) }
        }
        for (idx, id) in ids.enumerated() {
            if isCancelled?() == true { return [] }
            progress?(Float(idx) / Float(ids.count), "Seite \(idx + 1) von \(ids.count)…")
            var strokes: [InkStroke] = []
            if let searchData = zip.extract("search/" + id) {
                strokes.append(contentsOf: textStrokes(from: searchData))
                strokes.append(contentsOf: ocrStrokes(from: searchData))
            }
            // Bildanhang auf der ersten Seite einbetten (nur wenn vorhanden).
            if idx == 0, let img = imageAttachments.first {
                let registered = ImageAssetStore.shared.register(img)
                let width: CGFloat = 0.44
                let pixelAspect = max(0.2, min(5, registered.pixelSize.width / max(1, registered.pixelSize.height)))
                let height = min(0.60, width / pixelAspect)
                let rect = CGRect(x: (1 - width) * 0.5, y: 0.06, width: width, height: height)
                let tl = CGPoint(x: rect.minX, y: rect.minY)
                let tr = CGPoint(x: rect.maxX, y: rect.minY)
                let br = CGPoint(x: rect.maxX, y: rect.maxY)
                let bl = CGPoint(x: rect.minX, y: rect.maxY)
                let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
                var imageStroke = InkStroke(
                    tool: .fineliner, samples: [],
                    shape: shape,
                    isImage: true, imageAssetID: registered.id,
                    originalImageAssetID: registered.id, imageCropRect: CGRect(x: 0, y: 0, width: 1, height: 1))
                imageStroke.setShape(shape)
                strokes.append(imageStroke)
            }
            result.append(NotebookPage(strokes: strokes, template: .defaultBlankA5))
        }
        progress?(1, "Fertig")
        return result
    }

    // MARK: Getippte Textfelder (Suchindex: f3 Texte + f4 Wortboxes)

    private struct WordBox {
        let index: Int
        let origin: CGPoint
        let size: CGSize
    }

    private static func textStrokes(from data: Data) -> [InkStroke] {
        let fields = GNProtobuf.fields(data)
        let texts: [String] = fields.compactMap {
            guard $0.number == 3, let s = GNProtobuf.string($0.value), !s.isEmpty else { return nil }
            return s
        }
        let wordBlocks: [Data] = fields.compactMap {
            guard $0.number == 4, case .bytes(let b) = $0.value, b.count > 2 else { return nil }
            return b
        }
        var strokes: [InkStroke] = []
        for (text, block) in zip(texts, wordBlocks) {
            let sub = GNProtobuf.fields(block)
            var words: [WordBox] = []
            var boundsOffset: CGPoint? = nil
            for f in sub {
                if f.number == 2, case .bytes(let wbData) = f.value {
                    if let box = parseWordBox(wbData) { words.append(box) }
                } else if f.number == 3, case .bytes(let bData) = f.value {
                    let bf = GNProtobuf.fields(bData)
                    let vals = bf.compactMap { GNProtobuf.float32($0.value) }
                    // (1, 1, originX, originY) — die ersten zwei Werte sind Skalierung.
                    if vals.count >= 4, abs(vals[0] - 1) < 0.01, abs(vals[1] - 1) < 0.01 {
                        boundsOffset = CGPoint(x: vals[2], y: vals[3])
                    }
                }
            }
            guard !words.isEmpty else {
                let data = TextBoxData(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                       formatting: defaultFormatting())
                strokes.append(TextBoxGeometry.make(rect: rectFromRef(CGRect(x: 40, y: 40, width: 360, height: 46)),
                                                    data: data))
                continue
            }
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
            let fontSize = Int(max(14, min(48, round(maxH * 0.95))))
            var fmt = defaultFormatting()
            fmt.fontSize = fontSize
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let data = TextBoxData(text: clean, formatting: fmt)
            strokes.append(TextBoxGeometry.make(rect: rectFromRef(boxRef), data: data))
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
                if case .varint(let v) = f.value { index = Int(v) }
            case 3:
                if case .bytes(let rectData) = f.value {
                    for rf in GNProtobuf.fields(rectData) {
                        guard case .bytes(let pointData) = rf.value else { continue }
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

    private static func ocrStrokes(from data: Data) -> [InkStroke] {
        var seen: [String: String] = [:]
        for f in GNProtobuf.fields(data) where f.number == 6 {
            guard case .bytes(let blob) = f.value else { continue }
            let sub = GNProtobuf.fields(blob)
            var rect: CGRect? = nil
            var candidate: String? = nil
            for sf in sub {
                if sf.number == 1, case .bytes(let rectData) = sf.value {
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
            fmt.fontSize = Int(max(13, min(44, round(r.height * 0.58))))
            fmt.isItalic = true
            fmt.colorHex = "1D1B1C"
            let text = TextBoxData(text: word.trimmingCharacters(in: .whitespacesAndNewlines),
                                   formatting: fmt)
            return TextBoxGeometry.make(rect: rectFromRef(r), data: text)
        }
    }

    private static func parseOCRRect(_ data: Data) -> CGRect? {
        let fields = GNProtobuf.fields(data)
        var points: [CGPoint] = []
        for f in fields where f.number == 1 || f.number == 2 {
            guard case .bytes(let pData) = f.value else { continue }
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

    private static func rectFromRef(_ ref: CGRect) -> CGRect {
        CGRect(x: max(0.01, min(0.96, ref.origin.x / refWidth)),
               y: max(0.01, min(0.96, ref.origin.y / refHeight)),
               width: max(0.03, min(0.94, ref.width / refWidth)),
               height: max(0.02, min(0.94, ref.height / refHeight)))
    }
}
