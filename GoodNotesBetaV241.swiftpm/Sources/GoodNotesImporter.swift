import Foundation
import UIKit
import CoreGraphics

// V241 (#4): Echter `.goodnotes`-Import (GoodNotes 5/6 Container).
//
// Dateiformat (rekonstruiert, u. a. gegen „Speicher Beispiel Erweitert.goodnotes“
// verifiziert):
//  • ZIP-Archiv: `notes/<UUID>` je Seite (Protobuf, ggf. als feld-7-Records oder
//    delimited Nachrichten), `index.notes.pb` (Seitenliste), `index.events.pb`
//    (Erstellungs-/Reihenfolgen-/Lösch-Events), `index.attachments.pb`
//    (Anhangs-Zuordnung), `attachments/<UUID>` (PDF-Hintergründe/Bilder).
//  • Strichdaten: Protobuf-Feld mit Apple-LZ4-Rahmen (`bv41`/`bv4-` … `bv4$`)
//    → Troy-Hanson-TPL-Bild (Punkte je nach Schema) + Protobuf-Trailer
//    (Farbe f4, Highlighter-Flag f5, Move-Offset f6, Tape-Flag f20).
//  • Koordinaten intern in PDF-Punkten × 11/6; hier auf 0...1-Seitenanteile
//    normiert (× 6/11, dann durch die Seitenmasse in pt).
//
// Bewusste Improvisationen (V1, dokumentiert):
//  • Erased-Schema-0-Stroke (values[9]-Mesh) wird nicht als eigener Pfad
//    importiert (Stift-Reste), Kandidaten-Pfad greift als Fallback.
//  • Outline-/CGPath-Spezialformen (Brush-Umrisse) werden als Mittelpunkt-
//    Polylinie importiert (editierbar), nicht als exakte Füllkontur.
//  • Type-31-Shapes werden (noch) nicht importiert; Type-35 + Feld-9 schon.
//  • Sticky Notes werden nicht als eigenes Objekt importiert (ihr Text kann
//    als Textfeld auftauchen).
//  • Jitter-Bewertung der Kandidaten-Pfade vereinfacht (Länge/Trefferquote).
enum GoodNotesImporter {

    // MARK: - Öffentliche API

    /// Importiert eine `.goodnotes`-Datei zu bearbeitbaren Seiten.
    /// Gibt `nil` zurück, wenn die Datei kein unterstütztes Container-
    /// Format ist (Aufrufer zeigt dann die bisherige Fehlerkarte).
    static func importGoodNotes(data: Data) -> [NotebookPage]? {
        guard let members = unzip(data), !members.isEmpty else { return nil }
        let importer = Archive(members: members)
        let pages = importer.buildPages()
        return pages.isEmpty ? nil : pages
    }

    /// Leichte Seitenzählung für die Import-Analyse (ohne Asset-Registrierung).
    static func goodNotesPageCount(data: Data) -> Int? {
        guard let members = unzip(data), !members.isEmpty else { return nil }
        let importer = Archive(members: members)
        let entries = importer.pageEntries()
        return entries.isEmpty ? nil : entries.count
    }

    // MARK: - ZIP-Lesen (zentrales Verzeichnis + lokale Header, Store/Deflate)

    private static func u16le(_ b: [UInt8], _ off: Int) -> Int? {
        guard off >= 0, off + 2 <= b.count else { return nil }
        return Int(b[off]) | (Int(b[off + 1]) << 8)
    }
    private static func u32le(_ b: [UInt8], _ off: Int) -> Int? {
        guard off >= 0, off + 4 <= b.count else { return nil }
        return Int(b[off]) | (Int(b[off + 1]) << 8) | (Int(b[off + 2]) << 16) | (Int(b[off + 3]) << 24)
    }

    static func unzip(_ data: Data) -> [String: Data]? {
        let b = [UInt8](data)
        guard b.count > 22 else { return nil }
        var result: [String: Data] = [:]
        // End-of-central-directory suchen.
        var eocd: Int? = nil
        var scan = b.count - 22
        while scan >= 0 {
            if b[scan] == 0x50, b[scan + 1] == 0x4B, b[scan + 2] == 0x05, b[scan + 3] == 0x06 {
                eocd = scan
                break
            }
            scan -= 1
        }
        if let eocd, let cdCount = u16le(b, eocd + 10), let cdOffset = u32le(b, eocd + 16) {
            var p = cdOffset
            for _ in 0..<cdCount {
                guard p + 46 <= b.count, b[p] == 0x50, b[p + 1] == 0x4B, b[p + 2] == 0x01, b[p + 3] == 0x02,
                      let method = u16le(b, p + 10), let compSize = u32le(b, p + 20),
                      let nameLen = u16le(b, p + 28), let extraLen = u16le(b, p + 30),
                      let commentLen = u16le(b, p + 32), let localOff = u32le(b, p + 42),
                      p + 46 + nameLen <= b.count,
                      localOff + 30 <= b.count,
                      b[localOff] == 0x50, b[localOff + 1] == 0x4B, b[localOff + 2] == 0x03, b[localOff + 3] == 0x04,
                      let lNameLen = u16le(b, localOff + 26), let lExtraLen = u16le(b, localOff + 28)
                else { break }
                let nameBytes = Array(b[(p + 46)..<(p + 46 + nameLen)])
                let name = String(bytes: nameBytes, encoding: .utf8) ?? ""
                let dataStart = localOff + 30 + lNameLen + lExtraLen
                if !name.isEmpty, !name.hasSuffix("/"), dataStart + compSize <= b.count {
                    let comp = Array(b[dataStart..<(dataStart + compSize)])
                    let decoded: [UInt8]?
                    switch method {
                    case 0: decoded = comp
                    case 8: decoded = inflate(comp)
                    default: decoded = nil
                    }
                    if let decoded {
                        result[name] = Data(decoded)
                    }
                }
                p += 46 + nameLen + extraLen + commentLen
            }
            if !result.isEmpty { return result }
        }
        // Fallback: lokale Header sequenziell lesen (nur ohne Data-Descriptor).
        var p = 0
        while p + 30 <= b.count, b[p] == 0x50, b[p + 1] == 0x4B, b[p + 2] == 0x03, b[p + 3] == 0x04,
              let method = u16le(b, p + 8), let compSize = u32le(b, p + 18),
              let nameLen = u16le(b, p + 26), let extraLen = u16le(b, p + 28),
              p + 30 + nameLen + extraLen + compSize <= b.count {
            let name = String(bytes: Array(b[(p + 30)..<(p + 30 + nameLen)]), encoding: .utf8) ?? ""
            let comp = Array(b[(p + 30 + nameLen + extraLen)..<(p + 30 + nameLen + extraLen + compSize)])
            let decoded: [UInt8]? = (method == 0) ? comp : (method == 8 ? inflate(comp) : nil)
            if let decoded, !name.isEmpty, !name.hasSuffix("/") {
                result[name] = Data(decoded)
            }
            p += 30 + nameLen + extraLen + compSize
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Inflate (RFC 1951, puff-artige Huffman-Dekodierung)

    private struct BitReader {
        let bytes: [UInt8]
        var pos = 0
        var bitBuf = 0
        var bitCnt = 0
        mutating func bits(_ n: Int) -> Int? {
            while bitCnt < n {
                guard pos < bytes.count else { return nil }
                bitBuf |= Int(bytes[pos]) << bitCnt
                pos += 1
                bitCnt += 8
            }
            let v = bitBuf & ((1 << n) - 1)
            bitBuf >>= n
            bitCnt -= n
            return v
        }
        mutating func alignToByte() {
            bitBuf = 0
            bitCnt = 0
        }
    }

    private struct HuffmanTable {
        let counts: [Int]   // counts[len] für len 0...15
        let symbols: [Int]  // Symbole in kanonischer Code-Reihenfolge
    }

    private static func buildHuffman(lengths: [Int]) -> HuffmanTable? {
        var counts = [Int](repeating: 0, count: 16)
        for l in lengths {
            if l < 0 || l > 15 { return nil }
            counts[l] += 1
        }
        if counts[0] == lengths.count { return nil }
        // Übervoll/heillos prüfen (puff-Stil).
        var left = 1
        for len in 1...15 {
            left <<= 1
            left -= counts[len]
            if left < 0 { return nil }
        }
        var offs = [Int](repeating: 0, count: 16)
        for len in 1...15 {
            offs[len] = offs[len - 1] + counts[len - 1]
        }
        var symbols = [Int](repeating: 0, count: lengths.count)
        for (sym, l) in lengths.enumerated() where l > 0 {
            symbols[offs[l]] = sym
            offs[l] += 1
        }
        return HuffmanTable(counts: counts, symbols: symbols)
    }

    private static func decodeHuffman(_ r: inout BitReader, _ t: HuffmanTable) -> Int? {
        var code = 0
        var first = 0
        var index = 0
        for len in 1...15 {
            guard let bit = r.bits(1) else { return nil }
            code |= bit
            let count = t.counts[len]
            if code - count < first {
                let idx = index + (code - first)
                guard idx >= 0, idx < t.symbols.count else { return nil }
                return t.symbols[idx]
            }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        return nil
    }

    static func inflate(_ bytes: [UInt8]) -> [UInt8]? {
        var r = BitReader(bytes: bytes)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 3)
        let lenBase = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
        let lenExtra = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0]
        let distBase = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577]
        let distExtra = [0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13]
        var blocks = 0
        while true {
            guard let bfinal = r.bits(1), let btype = r.bits(2) else { return nil }
            blocks += 1
            if blocks > 10000 { return nil }
            switch btype {
            case 0:
                r.alignToByte()
                guard r.pos + 4 <= bytes.count else { return nil }
                let len = Int(bytes[r.pos]) | (Int(bytes[r.pos + 1]) << 8)
                let nlen = Int(bytes[r.pos + 2]) | (Int(bytes[r.pos + 3]) << 8)
                guard (len ^ nlen) == 0xFFFF else { return nil }
                r.pos += 4
                guard r.pos + len <= bytes.count else { return nil }
                out.append(contentsOf: bytes[r.pos..<(r.pos + len)])
                r.pos += len
            case 1, 2:
                let litLengths: [Int]
                let distLengths: [Int]
                if btype == 1 {
                    var ll = [Int](repeating: 8, count: 288)
                    for i in 144...255 { ll[i] = 9 }
                    for i in 256...279 { ll[i] = 7 }
                    litLengths = ll
                    distLengths = [Int](repeating: 5, count: 30)
                } else {
                    guard let hlit = r.bits(5), let hdist = r.bits(5), let hclen = r.bits(4) else { return nil }
                    let nLit = hlit + 257
                    let nDist = hdist + 1
                    let order = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15]
                    var clen = [Int](repeating: 0, count: 19)
                    for i in 0..<(hclen + 4) {
                        guard let v = r.bits(3) else { return nil }
                        clen[order[i]] = v
                    }
                    guard let cTable = buildHuffman(lengths: clen) else { return nil }
                    var combined = [Int](repeating: 0, count: nLit + nDist)
                    var idx = 0
                    while idx < nLit + nDist {
                        guard let sym = decodeHuffman(&r, cTable) else { return nil }
                        switch sym {
                        case 0...15:
                            combined[idx] = sym
                            idx += 1
                        case 16:
                            guard idx > 0, let rep = r.bits(2) else { return nil }
                            let prev = combined[idx - 1]
                            for _ in 0..<(rep + 3) {
                                guard idx < combined.count else { return nil }
                                combined[idx] = prev
                                idx += 1
                            }
                        case 17:
                            guard let rep = r.bits(3) else { return nil }
                            for _ in 0..<(rep + 3) {
                                guard idx < combined.count else { return nil }
                                combined[idx] = 0
                                idx += 1
                            }
                        case 18:
                            guard let rep = r.bits(7) else { return nil }
                            for _ in 0..<(rep + 11) {
                                guard idx < combined.count else { return nil }
                                combined[idx] = 0
                                idx += 1
                            }
                        default:
                            return nil
                        }
                    }
                    litLengths = Array(combined[0..<nLit])
                    distLengths = Array(combined[nLit..<(nLit + nDist)])
                }
                guard let litTable = buildHuffman(lengths: litLengths),
                      let distTable = buildHuffman(lengths: distLengths) else { return nil }
                while true {
                    guard let sym = decodeHuffman(&r, litTable) else { return nil }
                    if sym < 256 {
                        out.append(UInt8(sym))
                    } else if sym == 256 {
                        break
                    } else {
                        let li = sym - 257
                        guard li >= 0, li < lenBase.count, let extra = r.bits(lenExtra[li]) else { return nil }
                        let length = lenBase[li] + extra
                        guard let dsym = decodeHuffman(&r, distTable), dsym >= 0, dsym < distBase.count,
                              let dextra = r.bits(distExtra[dsym]) else { return nil }
                        let dist = distBase[dsym] + dextra
                        guard dist >= 1, dist <= out.count else { return nil }
                        var src = out.count - dist
                        for _ in 0..<length {
                            out.append(out[src])
                            src += 1
                        }
                    }
                }
            default:
                return nil
            }
            if bfinal == 1 { break }
        }
        return out
    }

    // MARK: - Protobuf-Wire (strikt)

    enum WireValue {
        case varint(UInt64)
        case bytes([UInt8])
        case fixed32(Float)
        case fixed64(Double)
    }
    struct WireField {
        let number: Int
        let value: WireValue
        var bytesValue: [UInt8]? {
            if case .bytes(let b) = value { return b }
            return nil
        }
        var varintValue: UInt64? {
            if case .varint(let v) = value { return v }
            return nil
        }
        var fixedFloat: Float? {
            if case .fixed32(let f) = value { return f }
            return nil
        }
        var stringValue: String? {
            guard let b = bytesValue else { return nil }
            return String(bytes: b, encoding: .utf8)
        }
    }

    struct WireError: Error {}

    static func parseWire(_ bytes: [UInt8]) throws -> [WireField] {
        var fields: [WireField] = []
        var i = 0
        func readVarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard i < bytes.count else { throw WireError() }
                let byte = bytes[i]
                i += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { break }
                shift += 7
                if shift > 63 { throw WireError() }
            }
            return result
        }
        while i < bytes.count {
            let tag = try readVarint()
            let number = Int(tag >> 3)
            let wireType = Int(tag & 7)
            guard number > 0 else { throw WireError() }
            switch wireType {
            case 0:
                fields.append(WireField(number: number, value: .varint(try readVarint())))
            case 1:
                guard i + 8 <= bytes.count else { throw WireError() }
                var v: UInt64 = 0
                for k in 0..<8 { v |= UInt64(bytes[i + k]) << (8 * k) }
                i += 8
                fields.append(WireField(number: number, value: .fixed64(Double(bitPattern: v))))
            case 2:
                let len64 = try readVarint()
                guard len64 <= UInt64(bytes.count - i), i + Int(len64) <= bytes.count else { throw WireError() }
                let len = Int(len64)
                fields.append(WireField(number: number, value: .bytes(Array(bytes[i..<(i + len)]))))
                i += len
            case 5:
                guard i + 4 <= bytes.count else { throw WireError() }
                let bits = UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8) | (UInt32(bytes[i + 2]) << 16) | (UInt32(bytes[i + 3]) << 24)
                i += 4
                fields.append(WireField(number: number, value: .fixed32(Float(bitPattern: bits))))
            default:
                throw WireError()
            }
        }
        return fields
    }

    static func tryParseWire(_ bytes: [UInt8]) -> [WireField]? {
        try? parseWire(bytes)
    }

    static func fields(_ list: [WireField], _ n: Int) -> [WireField] {
        list.filter { $0.number == n }
    }
    static func firstBytes(_ list: [WireField], _ n: Int) -> [UInt8]? {
        fields(list, n).first?.bytesValue
    }
    static func firstString(_ list: [WireField], _ n: Int) -> String? {
        fields(list, n).first?.stringValue
    }
    static func firstVarint(_ list: [WireField], _ n: Int) -> UInt64? {
        fields(list, n).first?.varintValue
    }
    static func firstFixedFloat(_ list: [WireField], _ n: Int) -> Float? {
        fields(list, n).first?.fixedFloat
    }

    /// Records wie im Parser: erst strikt als eine Nachricht (bei Feld 7 die
    /// Unter-Nachrichten), sonst als delimited Folge (varint-Länge + Nachricht).
    static func decodeRecords(_ data: Data) -> [[WireField]] {
        let bytes = [UInt8](data)
        if bytes.isEmpty { return [] }
        if let msg = tryParseWire(bytes) {
            let f7 = fields(msg, 7).compactMap { $0.bytesValue }
            if !f7.isEmpty {
                let recs = f7.compactMap { tryParseWire($0) }
                if !recs.isEmpty { return recs }
            }
            return [msg]
        }
        // Delimited Nachrichten.
        var records: [[WireField]] = []
        var i = 0
        func readVarintAt(_ start: Int) -> (UInt64, Int)? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            var p = start
            while p < bytes.count {
                let byte = bytes[p]
                p += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return (result, p) }
                shift += 7
                if shift > 63 { return nil }
            }
            return nil
        }
        while i < bytes.count {
            guard let (len, after) = readVarintAt(i), len <= UInt64(bytes.count - after) else { break }
            let slice = Array(bytes[after..<(after + Int(len))])
            guard let rec = tryParseWire(slice) else { break }
            records.append(rec)
            i = after + Int(len)
        }
        if !records.isEmpty { return records }
        if let msg = tryParseWire(bytes) { return [msg] }
        return []
    }

    // MARK: - Apple-LZ4 (`bv41`/`bv4-` … `bv4$`, 64-KiB-Historie)

    static func decodeAppleLZ4(_ data: [UInt8]) -> (out: [UInt8], consumed: Int)? {
        func decodeBlock(_ src: [UInt8], expected: Int, history: [UInt8]) -> [UInt8]? {
            var out: [UInt8] = []
            out.reserveCapacity(expected)
            var pos = 0
            let histStart = max(0, history.count - 65536)
            while pos < src.count {
                let token = src[pos]
                pos += 1
                var litLen = Int(token >> 4)
                if litLen == 15 {
                    while true {
                        guard pos < src.count else { return nil }
                        let ext = Int(src[pos])
                        pos += 1
                        litLen += ext
                        if ext != 255 { break }
                    }
                }
                guard pos + litLen <= src.count else { return nil }
                out.append(contentsOf: src[pos..<(pos + litLen)])
                pos += litLen
                if pos == src.count { break }
                guard pos + 2 <= src.count else { return nil }
                let offset = Int(src[pos]) | (Int(src[pos + 1]) << 8)
                pos += 2
                guard offset > 0, offset <= (history.count - histStart) + out.count else { return nil }
                var matchLen = Int(token & 15)
                if matchLen == 15 {
                    while true {
                        guard pos < src.count else { return nil }
                        let ext = Int(src[pos])
                        pos += 1
                        matchLen += ext
                        if ext != 255 { break }
                    }
                }
                matchLen += 4
                for _ in 0..<matchLen {
                    let combinedCount = (history.count - histStart) + out.count
                    let idx = combinedCount - offset
                    let byte: UInt8
                    if idx < history.count - histStart {
                        byte = history[histStart + idx]
                    } else {
                        byte = out[idx - (history.count - histStart)]
                    }
                    out.append(byte)
                }
            }
            return out.count == expected ? out : nil
        }
        var output: [UInt8] = []
        var pos = 0
        while true {
            guard pos + 4 <= data.count else { return nil }
            let magic = Array(data[pos..<(pos + 4)])
            pos += 4
            if magic == [0x62, 0x76, 0x34, 0x24] { // bv4$
                return (output, pos)
            }
            guard magic == [0x62, 0x76, 0x34, 0x31] || magic == [0x62, 0x76, 0x34, 0x2D] else { return nil } // bv41 / bv4-
            guard pos + 8 <= data.count,
                  let uSize = u32le(data, pos), let sSize = u32le(data, pos + 4) else { return nil }
            pos += 8
            guard pos + sSize <= data.count, uSize >= 0 else { return nil }
            let block = Array(data[pos..<(pos + sSize)])
            pos += sSize
            if magic[3] == 0x2D {
                guard block.count == uSize else { return nil }
                output.append(contentsOf: block)
            } else {
                guard let decoded = decodeBlock(block, expected: uSize, history: output) else { return nil }
                output.append(contentsOf: decoded)
            }
        }
    }

    static func findMagic(_ haystack: [UInt8], _ needle: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        var i = 0
        while i + needle.count <= haystack.count {
            if haystack[i] == needle[0] {
                var ok = true
                for k in 1..<needle.count where haystack[i + k] != needle[k] { ok = false; break }
                if ok { return i }
            }
            i += 1
        }
        return nil
    }

    // MARK: - TPL (Troy Hanson, generisch)

    indirect enum TplValue {
        case int(Int64)
        case float(Double)
        case string(String)
        case bytes([UInt8])
        case array([TplValue])
        case tuple([TplValue])
    }

    private enum TplNode {
        case scalar(Character)
        case structNode([TplNode])   // S(...)
        case arrayNode([TplNode])    // A(...)
    }

    static func decodeTPL(_ data: [UInt8]) -> (format: String, values: [TplValue])? {
        guard data.count >= 9, data[0] == 0x74, data[1] == 0x70, data[2] == 0x6C else { return nil }
        let flags = data[3]
        if flags & 1 != 0 { return nil } // big-endian nicht unterstützt
        guard let imageSize = u32le(data, 4), imageSize == data.count else { return nil }
        var end = 8
        while end < data.count, data[end] != 0 { end += 1 }
        guard end < data.count else { return nil }
        guard let format = String(bytes: data[8..<end], encoding: .ascii) else { return nil }
        guard let nodes = parseTplFormat(format) else { return nil }
        var cursor = end + 1
        func take(_ n: Int) -> [UInt8]? {
            guard n >= 0, cursor + n <= data.count else { return nil }
            defer { cursor += n }
            return Array(data[cursor..<(cursor + n)])
        }
        func u32() -> Int? {
            guard let b = take(4) else { return nil }
            return Int(b[0]) | (Int(b[1]) << 8) | (Int(b[2]) << 16) | (Int(b[3]) << 24)
        }
        func decodeValue(_ node: TplNode) -> TplValue? {
            switch node {
            case .structNode(let children):
                var vals: [TplValue] = []
                for c in children {
                    guard let v = decodeValue(c) else { return nil }
                    vals.append(v)
                }
                return .tuple(vals)
            case .arrayNode(let children):
                guard let count = u32(), count >= 0, count <= 2_000_000 else { return nil }
                var vals: [TplValue] = []
                vals.reserveCapacity(count)
                if children.count == 1 {
                    for _ in 0..<count {
                        guard let v = decodeValue(children[0]) else { return nil }
                        vals.append(v)
                    }
                } else {
                    for _ in 0..<count {
                        var tupleVals: [TplValue] = []
                        for c in children {
                            guard let v = decodeValue(c) else { return nil }
                            tupleVals.append(v)
                        }
                        vals.append(.tuple(tupleVals))
                    }
                }
                return .array(vals)
            case .scalar(let token):
                switch token {
                case "s":
                    guard let size = u32() else { return nil }
                    guard let raw = take(max(size - 1, 0)) else { return nil }
                    return .string(String(bytes: raw, encoding: .utf8) ?? "")
                case "B":
                    guard let size = u32(), let raw = take(size) else { return nil }
                    return .bytes(raw)
                case "c":
                    guard let b = take(1) else { return nil }
                    return .int(Int64(Int8(bitPattern: b[0])))
                case "j":
                    guard let b = take(2) else { return nil }
                    return .int(Int64(Int16(bitPattern: UInt16(b[0]) | (UInt16(b[1]) << 8))))
                case "v":
                    guard let b = take(2) else { return nil }
                    return .int(Int64(UInt16(b[0]) | (UInt16(b[1]) << 8)))
                case "i":
                    guard let b = take(4) else { return nil }
                    let u = UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
                    return .int(Int64(Int32(bitPattern: u)))
                case "u":
                    guard let b = take(4) else { return nil }
                    return .int(Int64(UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)))
                case "I":
                    guard let b = take(8) else { return nil }
                    var u: UInt64 = 0
                    for k in 0..<8 { u |= UInt64(b[k]) << (8 * k) }
                    return .int(Int64(bitPattern: u))
                case "U":
                    guard let b = take(8) else { return nil }
                    var u: UInt64 = 0
                    for k in 0..<8 { u |= UInt64(b[k]) << (8 * k) }
                    return .int(Int64(bitPattern: u))
                case "f":
                    guard let b = take(8) else { return nil }
                    var u: UInt64 = 0
                    for k in 0..<8 { u |= UInt64(b[k]) << (8 * k) }
                    return .float(Double(bitPattern: u))
                default:
                    return nil
                }
            }
        }
        var values: [TplValue] = []
        for node in nodes {
            guard let v = decodeValue(node) else { return nil }
            values.append(v)
        }
        guard cursor == data.count else { return nil }
        return (format, values)
    }

    private static func parseTplFormat(_ format: String) -> [TplNode]? {
        let chars = Array(format)
        var pos = 0
        func group(_ terminator: Character?) -> [TplNode]? {
            var nodes: [TplNode] = []
            while pos < chars.count {
                let token = chars[pos]
                pos += 1
                if token == ")" {
                    return terminator == ")" ? nodes : nil
                }
                if token == "A" || token == "S" {
                    guard pos < chars.count, chars[pos] == "(" else { return nil }
                    pos += 1
                    guard let children = group(")") else { return nil }
                    nodes.append(token == "S" ? .structNode(children) : .arrayNode(children))
                } else if "jviuIUcsfB".contains(token) {
                    nodes.append(.scalar(token))
                } else {
                    return nil
                }
            }
            return terminator == nil ? nodes : nil
        }
        return group(nil)
    }

    static func u32ToFloat32(_ v: Int64) -> Float {
        Float(bitPattern: UInt32(bitPattern: Int32(truncatingIfNeeded: v)))
    }
    static func tplNumber(_ v: TplValue) -> Double? {
        switch v {
        case .int(let i): return Double(i)
        case .float(let f): return f
        default: return nil
        }
    }
    static func tplFloat32(_ v: TplValue) -> Double {
        if case .int(let i) = v { return Double(u32ToFloat32(i)) }
        return tplNumber(v) ?? 0
    }

    // MARK: - Punkte aus TPL (Schemata 1/2 + Kandidaten)

    struct ImportedPoint {
        var x: Double
        var y: Double
        var pressure: Double = 0
        var force: Double? = nil      // Schema 2: reales frc
        var azimuth: Double = 0
        var altitude: Double = 1.35
    }

    static func isValidCoord(_ v: Double) -> Bool {
        if v.isNaN || v.isInfinite { return false }
        if v < -5000 || v > 5000 { return false }
        if abs(v) > 0 && abs(v) < 1e-6 { return false }
        return true
    }
    static func isValidPressure(_ p: Double) -> Bool {
        p.isFinite && p >= 0 && p <= 1000
    }

    static func extractPoints(format: String, values: [TplValue]) -> (groups: [[ImportedPoint]], defaultWidth: Double) {
        // default_width wie der Parser: erstes Top-Level-int (Float32-Bitpattern)
        // in [0.05, 100], sonst (nur bei Legacy "A(S(") values[1] als int.
        var defaultWidth = 1.0
        let widthFromList = format.contains("A(S(")
        widthLoop: for val in values {
            switch val {
            case .int(let i):
                let w = Double(u32ToFloat32(i))
                if w >= 0.05 && w <= 100 { defaultWidth = w; break widthLoop }
            case .array(let arr):
                if widthFromList, arr.count > 1, case .int(let i) = arr[1] {
                    let w = Double(u32ToFloat32(i))
                    if w >= 0.05 && w <= 100 { defaultWidth = w; break widthLoop }
                }
            default:
                break
            }
        }
        let defaultRadius = defaultWidth / 2
        let isPencilFormat = format.contains("A(S(uuuuuuuuuuu")

        func tupleNums(_ v: TplValue) -> [Double]? {
            if case .tuple(let t) = v { return t.map { tplFloat32($0) } }
            return nil
        }
        func arrayVals(_ idx: Int) -> [TplValue]? {
            guard idx >= 0, idx < values.count, case .array(let a) = values[idx] else { return nil }
            return a
        }

        // Schema 1: "A(S(uuuu))" (ohne 11-Tupel) — values[3]=Paare, values[4]=Quads.
        if format.contains("A(S(uuuu))") && !isPencilFormat {
            if let quads = arrayVals(4), !quads.isEmpty {
                var visFlags: [Int] = []
                var visValid = false
                if let flags = arrayVals(2) {
                    var all01 = true
                    var ints: [Int] = []
                    for f in flags {
                        if case .int(let i) = f, i == 0 || i == 1 { ints.append(Int(i)) } else { all01 = false; break }
                    }
                    if all01 { visFlags = ints; visValid = true }
                }
                var groups: [[ImportedPoint]] = []
                var g: [ImportedPoint] = []
                func appendPt(_ x: Double, _ y: Double) {
                    guard isValidCoord(x), isValidCoord(y) else { return }
                    if let last = g.last, hypot(x - last.x, y - last.y) < 1e-3 { return }
                    g.append(ImportedPoint(x: x, y: y, pressure: defaultRadius))
                }
                if let pairs = arrayVals(3) {
                    for pair in pairs {
                        if let nums = tupleNums(pair), nums.count >= 2 { appendPt(nums[0], nums[1]) }
                    }
                }
                var segIdx = 0
                for quad in quads {
                    segIdx += 1
                    guard let nums = tupleNums(quad), nums.count >= 4 else { continue }
                    if visValid, segIdx < visFlags.count, visFlags[segIdx] == 0, !g.isEmpty {
                        groups.append(g)
                        g = []
                    }
                    appendPt(nums[0], nums[1])
                    appendPt(nums[2], nums[3])
                }
                if !g.isEmpty { groups.append(g) }
                let valid = groups.filter { $0.count >= 2 }
                if !valid.isEmpty { return (valid, defaultWidth) }
            }
            if let pairs = arrayVals(3), !pairs.isEmpty {
                var g: [ImportedPoint] = []
                for pair in pairs {
                    guard let nums = tupleNums(pair), nums.count >= 2 else { continue }
                    let (x, y) = (nums[0], nums[1])
                    guard isValidCoord(x), isValidCoord(y) else { continue }
                    if let last = g.last, hypot(x - last.x, y - last.y) < 1e-3 { continue }
                    g.append(ImportedPoint(x: x, y: y, pressure: defaultRadius))
                }
                if g.count >= 2 { return ([g], defaultWidth) }
            }
        }

        // Schema 2: Pencil (11-Tupel-Segmente in values[4], 5-Tupel-Start in values[3]).
        if isPencilFormat {
            var raw: [(x: Double, y: Double, az: Double, alt: Double, frc: Double)] = []
            func appendRaw(_ x: Double, _ y: Double, _ az0: Double, _ alt0: Double, _ frc0: Double) {
                guard isValidCoord(x), isValidCoord(y) else { return }
                if let last = raw.last, hypot(x - last.x, y - last.y) < 1e-3 { return }
                let az = (az0 >= -10 && az0 <= 10) ? az0 : 0
                let alt = (alt0 >= 0.01 && alt0 <= 1.65) ? alt0 : 1.35
                let frc = (frc0 >= 0.01 && frc0 <= 5.0) ? frc0 : 0.5
                raw.append((x, y, az, alt, frc))
            }
            if let starts = arrayVals(3) {
                for p5 in starts {
                    if let nums = tupleNums(p5), nums.count >= 5 {
                        appendRaw(nums[0], nums[1], nums[2], nums[3], nums[4])
                    }
                }
            }
            if let segs = arrayVals(4) {
                for p11 in segs {
                    if let nums = tupleNums(p11), nums.count >= 11 {
                        appendRaw(nums[1], nums[2], nums[3], nums[4], nums[5])
                        appendRaw(nums[6], nums[7], nums[8], nums[9], nums[10])
                    }
                }
            }
            if raw.count >= 2 {
                // Effektiver Radius über projizierte Ellipsen-Nib wie im Parser.
                var normals: [(x: Double, y: Double)] = []
                for i in 0..<raw.count {
                    let dxs: Double
                    let dys: Double
                    if i == 0 {
                        dxs = raw[1].x - raw[0].x; dys = raw[1].y - raw[0].y
                    } else if i == raw.count - 1 {
                        dxs = raw[i].x - raw[i - 1].x; dys = raw[i].y - raw[i - 1].y
                    } else {
                        dxs = raw[i + 1].x - raw[i - 1].x; dys = raw[i + 1].y - raw[i - 1].y
                    }
                    let ds = hypot(dxs, dys)
                    normals.append(ds > 1e-6 ? (-dys / ds, dxs / ds) : (0, 1))
                }
                var pts: [ImportedPoint] = []
                for i in 0..<raw.count {
                    let lo = max(0, i - 1)
                    let hi = min(raw.count, i + 2)
                    var sx = 0.0
                    var sy = 0.0
                    for j in lo..<hi { sx += normals[j].x; sy += normals[j].y }
                    let sn = hypot(sx, sy)
                    let nx = sn > 1e-6 ? sx / sn : 0.0
                    let ny = sn > 1e-6 ? sy / sn : 1.0
                    let s = raw[i]
                    let tilt = max(0.0, 1.20 - s.alt)
                    let rMinor = (defaultWidth * 0.5) * (0.42 + 0.58 * min(1.5, max(0.15, s.frc)))
                    let rMajor = rMinor + defaultWidth * 3.2 * pow(tilt, 1.15)
                    let ca = cos(s.az)
                    let sa = sin(s.az)
                    let projMajor = nx * ca + ny * sa
                    let projMinor = -nx * sa + ny * ca
                    let rEff = hypot(rMajor * projMajor, rMinor * projMinor)
                    pts.append(ImportedPoint(x: s.x, y: s.y, pressure: rEff, force: s.frc, azimuth: s.az, altitude: s.alt))
                }
                return ([pts], defaultWidth)
            }
        }

        // Kandidaten: flache Zahlenlisten (idx ≤ 5), 3-/5-/2er-Gruppen.
        struct Cand { var hasP: Bool; var pts: [ImportedPoint]; var idx: Int }
        var candidates: [Cand] = []
        for idx in 0..<min(6, values.count) {
            guard case .array(let arr) = values[idx], !arr.isEmpty,
                  arr.allSatisfy({ tplNumber($0) != nil }) else { continue }
            let nums = arr.map { tplFloat32($0) }
            // 3er: (x, y, p)
            if nums.count % 3 == 0 && nums.count >= 9 {
                var pts: [ImportedPoint] = []
                var ok = true
                var k = 0
                while k < nums.count {
                    let (x, y, p) = (nums[k], nums[k + 1], nums[k + 2])
                    if !isValidCoord(x) || !isValidCoord(y) || !isValidPressure(p) { ok = false; break }
                    if let last = pts.last, hypot(x - last.x, y - last.y) < 1e-3 { k += 3; continue }
                    pts.append(ImportedPoint(x: x, y: y, pressure: p))
                    k += 3
                }
                if ok && !pts.isEmpty { candidates.append(Cand(hasP: true, pts: pts, idx: idx)) }
            }
            // 5er: (x, y, p, w, angle)
            if nums.count % 5 == 0 && nums.count >= 15 {
                var pts: [ImportedPoint] = []
                var ok = true
                var k = 0
                while k < nums.count {
                    let (x, y, p) = (nums[k], nums[k + 1], nums[k + 2])
                    if !isValidCoord(x) || !isValidCoord(y) || !isValidPressure(p) { ok = false; break }
                    if let last = pts.last, hypot(x - last.x, y - last.y) < 1e-3 { k += 5; continue }
                    pts.append(ImportedPoint(x: x, y: y, pressure: p))
                    k += 5
                }
                if ok && !pts.isEmpty { candidates.append(Cand(hasP: true, pts: pts, idx: idx)) }
            }
            // 2er: (x, y)
            if nums.count % 2 == 0 && nums.count >= 4 {
                var pts: [ImportedPoint] = []
                var ok = true
                var k = 0
                while k < nums.count {
                    let (x, y) = (nums[k], nums[k + 1])
                    if !isValidCoord(x) || !isValidCoord(y) { ok = false; break }
                    if let last = pts.last, hypot(x - last.x, y - last.y) < 1e-3 { k += 2; continue }
                    pts.append(ImportedPoint(x: x, y: y, pressure: defaultRadius))
                    k += 2
                }
                if ok && !pts.isEmpty { candidates.append(Cand(hasP: false, pts: pts, idx: idx)) }
            }
        }
        // 4-Tupel-Mittelpunkte bei Pencil-Compoundformaten (idx ≥ 6).
        if isPencilFormat {
            for idx in 6..<values.count {
                guard case .array(let arr) = values[idx], !arr.isEmpty else { continue }
                var pts: [ImportedPoint] = []
                var ok = true
                for t in arr {
                    guard let nums = tupleNums(t), nums.count >= 4 else { ok = false; break }
                    let (x1, y1, x2, y2) = (nums[0], nums[1], nums[2], nums[3])
                    if !isValidCoord(x1) || !isValidCoord(y1) || !isValidCoord(x2) || !isValidCoord(y2) { ok = false; break }
                    let cx = (x1 + x2) / 2
                    let cy = (y1 + y2) / 2
                    if let last = pts.last, hypot(cx - last.x, cy - last.y) < 1e-3 { continue }
                    pts.append(ImportedPoint(x: cx, y: cy, pressure: defaultRadius))
                }
                if ok && !pts.isEmpty { candidates.append(Cand(hasP: false, pts: pts, idx: idx)) }
            }
        }
        if !candidates.isEmpty {
            let multi = candidates.filter { $0.pts.count >= 2 }
            let pool = multi.isEmpty ? candidates : multi
            let best = pool.sorted { a, b in
                if a.hasP != b.hasP { return a.hasP }
                if a.pts.count != b.pts.count { return a.pts.count > b.pts.count }
                return a.idx < b.idx
            }.first!
            let normal = best.pts.filter { !($0.x < 10 && $0.y < 10) }
            let chosen = normal.isEmpty ? best.pts : normal
            return ([chosen], defaultWidth)
        }
        return ([], defaultWidth)
    }

    // MARK: - Stroke-Feld (LZ4/TPL + Trailer)

    struct ImportedStroke {
        var pointGroups: [[ImportedPoint]]
        var widthInternal: Double
        var colorHex: String
        var alpha: Double
        var isHighlighter: Bool
        var isTape: Bool
        var isPencil: Bool
        var zOrder: Int
    }

    static func colorFromRGBA(r: Float, g: Float, b: Float) -> String {
        func c(_ v: Float) -> Int { min(255, max(0, Int((v * 255).rounded()))) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }

    static func parseStrokeField(_ fieldData: [UInt8]) -> ImportedStroke? {
        guard let pos = findMagic(fieldData, [0x62, 0x76, 0x34, 0x31]) else { return nil }
        guard let (lz4Data, consumed) = decodeAppleLZ4(Array(fieldData[pos...])) else { return nil }
        guard lz4Data.count >= 3, lz4Data[0] == 0x74, lz4Data[1] == 0x70, lz4Data[2] == 0x6C else { return nil }
        guard let tpl = decodeTPL(lz4Data) else { return nil }
        let (groups, width) = extractPoints(format: tpl.format, values: tpl.values)
        if groups.isEmpty { return nil }
        let trailer = Array(fieldData[(pos + consumed)...])
        var colorHex = "#000000"
        var alpha = 1.0
        var dx = 0.0
        var dy = 0.0
        var hlFlag = false
        var tapeFlag = false
        if let tmsg = tryParseWire(trailer) {
            for f in tmsg where f.number == 4 {
                if let cb = f.bytesValue, let cmsg = tryParseWire(cb) {
                    let r = firstFixedFloat(cmsg, 1) ?? 0
                    let g = firstFixedFloat(cmsg, 2) ?? 0
                    let b = firstFixedFloat(cmsg, 3) ?? 0
                    let a = firstFixedFloat(cmsg, 4) ?? 1
                    colorHex = colorFromRGBA(r: r, g: g, b: b)
                    alpha = Double(a)
                }
            }
            for f in tmsg where f.number == 6 {
                if let ob = f.bytesValue, let omsg = tryParseWire(ob), !ob.isEmpty {
                    dx = Double(firstFixedFloat(omsg, 1) ?? 0)
                    dy = Double(firstFixedFloat(omsg, 2) ?? 0)
                }
            }
            for f in tmsg {
                if f.number == 5, f.varintValue == 1 { hlFlag = true }
                if f.number == 20, f.bytesValue != nil, !(f.bytesValue!.isEmpty) { tapeFlag = true }
            }
        }
        var moved = groups
        if dx != 0 || dy != 0 {
            moved = groups.map { grp in grp.map { ImportedPoint(x: $0.x + dx, y: $0.y + dy, pressure: $0.pressure, force: $0.force, azimuth: $0.azimuth, altitude: $0.altitude) } }
        }
        let isPencil = tpl.format.contains("A(S(uuuuuuuuuuu")
        return ImportedStroke(
            pointGroups: moved, widthInternal: width, colorHex: colorHex, alpha: alpha,
            isHighlighter: alpha < 0.95 || hlFlag, isTape: tapeFlag, isPencil: isPencil, zOrder: 0)
    }

    // MARK: - Shapes (Type35 über Feld 21, Geometrie über Feld 9)

    struct ImportedShape {
        var points: [(x: Double, y: Double)]
        var widthInternal: Double
        var colorHex: String
        var alpha: Double
        var fillAlpha: Double
        var dashed: Bool
        var zOrder: Int
    }

    static func pointFromMessage(_ msg: [WireField]) -> (Double, Double)? {
        guard let fx = firstFixedFloat(msg, 1), let fy = firstFixedFloat(msg, 2) else { return nil }
        return (Double(fx), Double(fy))
    }

    static func parseCurves(_ container: [WireField]) -> [(x: Double, y: Double)] {
        var ptsDict: [Int: (Double, Double)] = [:]
        for f in container {
            guard let b = f.bytesValue, let sub = tryParseWire(b),
                  let pt = pointFromMessage(sub) else { continue }
            ptsDict[f.number] = pt
        }
        // Fall A: einzelne Bezier (Felder 1..4 als Punkte).
        if let p1 = ptsDict[1], let p2 = ptsDict[2], ptsDict[3] != nil || ptsDict[4] != nil {
            var pts: [(Double, Double)] = [p1]
            if let p3 = ptsDict[3], ptsDict[4] == nil {
                let pc = p2
                let pe = p3
                for j in 1...30 {
                    let t = Double(j) / 30.0
                    let u = 1 - t
                    pts.append((u*u*p1.0 + 2*u*t*pc.0 + t*t*pe.0, u*u*p1.1 + 2*u*t*pc.1 + t*t*pe.1))
                }
            } else if let p3 = ptsDict[3], let p4 = ptsDict[4] {
                let pc1 = p2
                let pc2 = p3
                let pe = p4
                for j in 1...30 {
                    let t = Double(j) / 30.0
                    let u = 1 - t
                    pts.append((u*u*u*p1.0 + 3*u*u*t*pc1.0 + 3*u*t*t*pc2.0 + t*t*t*pe.0,
                                u*u*u*p1.1 + 3*u*u*t*pc1.1 + 3*u*t*t*pc2.1 + t*t*t*pe.1))
                }
            } else {
                pts.append(p2)
            }
            return pts
        }
        if let p1 = ptsDict[1], let p3 = ptsDict[3], ptsDict[2] == nil, ptsDict[4] == nil {
            return [p1, p3]
        }
        // Fall B: Kommandofolgen (Feldnummer = Kommando, 3=Quad, 4=Cubic).
        var commands: [(Int, (Double, Double))] = []
        for f in container {
            guard let b = f.bytesValue, let item = tryParseWire(b) else { continue }
            var cmd = f.number
            if let first = item.first, (1...5).contains(first.number) { cmd = first.number }
            if let pt = pointFromMessage(item) { commands.append((cmd, pt)) }
        }
        var pts: [(Double, Double)] = []
        var i = 0
        while i < commands.count {
            let (cmd, pt) = commands[i]
            if cmd == 3, i + 1 < commands.count {
                let pc = pt
                let pe = commands[i + 1].1
                let ps = pts.last ?? pc
                for j in 1...30 {
                    let t = Double(j) / 30.0
                    let u = 1 - t
                    pts.append((u*u*ps.0 + 2*u*t*pc.0 + t*t*pe.0, u*u*ps.1 + 2*u*t*pc.1 + t*t*pe.1))
                }
                i += 2
                continue
            } else if cmd == 4, i + 2 < commands.count {
                let pc1 = pt
                let pc2 = commands[i + 1].1
                let pe = commands[i + 2].1
                let ps = pts.last ?? pc1
                for j in 1...30 {
                    let t = Double(j) / 30.0
                    let u = 1 - t
                    pts.append((u*u*u*ps.0 + 3*u*u*t*pc1.0 + 3*u*t*t*pc2.0 + t*t*t*pe.0,
                                u*u*u*ps.1 + 3*u*u*t*pc1.1 + 3*u*t*t*pc2.1 + t*t*t*pe.1))
                }
                i += 3
                continue
            }
            pts.append(pt)
            i += 1
        }
        return pts
    }

    static func moveOffset(from msg: [WireField]) -> (Double, Double) {
        for f in fields(msg, 6) {
            if let b = f.bytesValue, !b.isEmpty, let om = tryParseWire(b) {
                return (Double(firstFixedFloat(om, 1) ?? 0), Double(firstFixedFloat(om, 2) ?? 0))
            }
        }
        return (0, 0)
    }

    static func colorMessageHexAlpha(_ colorMsgBytes: [UInt8]) -> (String, Double)? {
        guard let cm = tryParseWire(colorMsgBytes) else { return nil }
        let r = firstFixedFloat(cm, 1) ?? 0
        let g = firstFixedFloat(cm, 2) ?? 0
        let b = firstFixedFloat(cm, 3) ?? 0
        let a = firstFixedFloat(cm, 4) ?? 1
        return (colorFromRGBA(r: r, g: g, b: b), Double(a))
    }

    static func shapeFromField9(record: [WireField]) -> ImportedShape? {
        guard let f7 = firstBytes(record, 7), let outer = tryParseWire(f7),
              let f9 = firstBytes(outer, 9), let shapeMsg = tryParseWire(f9) else { return nil }
        var points = parseCurves(shapeMsg)
        guard points.count >= 2 else { return nil }
        var dx = 0.0
        var dy = 0.0
        let offOuter = moveOffset(from: outer)
        if offOuter != (0, 0) { (dx, dy) = offOuter } else { (dx, dy) = moveOffset(from: record) }
        if dx != 0 || dy != 0 {
            points = points.map { ($0.x + dx, $0.y + dy) }
        }
        let width = Double(firstFixedFloat(shapeMsg, 15) ?? 1)
        var colorHex = "#1e1b1b"
        var alpha = 1.0
        if let cb = firstBytes(outer, 4), let (hex, a) = colorMessageHexAlpha(cb) {
            colorHex = hex
            alpha = a
        }
        var dashed = false
        if let b5 = firstBytes(shapeMsg, 5), let m5 = tryParseWire(b5),
           let b1 = firstBytes(m5, 1), b1.count >= 8 {
            var any = false
            var k = 0
            while k + 4 <= b1.count {
                let bits = UInt32(b1[k]) | (UInt32(b1[k + 1]) << 8) | (UInt32(b1[k + 2]) << 16) | (UInt32(b1[k + 3]) << 24)
                if Float(bitPattern: bits) > 0 { any = true }
                k += 4
            }
            dashed = any
        }
        return ImportedShape(points: points, widthInternal: width, colorHex: colorHex,
                             alpha: alpha, fillAlpha: 0, dashed: dashed, zOrder: 0)
    }

    static func shapeFromType35(msg21: [WireField]) -> ImportedShape? {
        // Position (f20 → f1-Punkt) und Größe (f21 → f2-Punkt) wie der Parser.
        var posX = 0.0
        var posY = 0.0
        if let b20 = firstBytes(msg21, 20), let m20 = tryParseWire(b20),
           let b1 = firstBytes(m20, 1), let mPt = tryParseWire(b1),
           let pt = pointFromMessage(mPt) {
            posX = pt.0
            posY = pt.1
        }
        var w = 0.0
        var h = 0.0
        if let b21 = firstBytes(msg21, 21), let m21 = tryParseWire(b21),
           let b2 = firstBytes(m21, 2), let mSz = tryParseWire(b2) {
            w = Double(firstFixedFloat(mSz, 1) ?? 0)
            h = Double(firstFixedFloat(mSz, 2) ?? 0)
        }
        guard w > 0, h > 0 else { return nil }
        // Farbe/Füllung (f30-Kaskade) und Strich (f31).
        var colorHex = "#1e1b1b"
        var alpha = 1.0
        var fillAlpha = 0.0
        if let b30 = firstBytes(msg21, 30), let m30 = tryParseWire(b30),
           let b1 = firstBytes(m30, 1), let mc = tryParseWire(b1),
           let brgb = firstBytes(mc, 1), let mrgb = tryParseWire(brgb) {
            let r = firstFixedFloat(mrgb, 1) ?? 0
            let g = firstFixedFloat(mrgb, 2) ?? 0
            let b = firstFixedFloat(mrgb, 3) ?? 0
            colorHex = colorFromRGBA(r: r, g: g, b: b)
            if let a = firstFixedFloat(mrgb, 4) { fillAlpha = min(1, max(0, Double(a))) }
        }
        var strokeWidth = 1.0
        var dashed = false
        if let b31 = firstBytes(msg21, 31), let m31 = tryParseWire(b31) {
            if let wf = firstFixedFloat(m31, 1) { strokeWidth = Double(wf) }
            if let b2 = firstBytes(m31, 2), let m2 = tryParseWire(b2),
               let bd = firstBytes(m2, 2), let md = tryParseWire(bd),
               let bdv = firstBytes(md, 1), bdv.count >= 8 {
                var any = false
                var k = 0
                while k + 4 <= bdv.count {
                    let bits = UInt32(bdv[k]) | (UInt32(bdv[k + 1]) << 8) | (UInt32(bdv[k + 2]) << 16) | (UInt32(bdv[k + 3]) << 24)
                    if Float(bitPattern: bits) > 0 { any = true }
                    k += 4
                }
                dashed = any
            }
            if let b3 = firstBytes(m31, 3), let m3 = tryParseWire(b3),
               let b1 = firstBytes(m3, 1), let m1 = tryParseWire(b1),
               let a = firstFixedFloat(m1, 4) {
                alpha = min(1, max(0, Double(a)))
            }
        }
        // Geometrie über Tag 22: Polygon-Normpunkte / Ellipse / Rechteck.
        var points: [(x: Double, y: Double)] = []
        if let b22 = firstBytes(msg21, 22), let m22 = tryParseWire(b22) {
            if let b3 = firstBytes(m22, 3), let m3 = tryParseWire(b3),
               let b1 = firstBytes(m3, 1), let m1 = tryParseWire(b1) {
                for item in fields(m1, 1) {
                    guard let ib = item.bytesValue, let mPt = tryParseWire(ib),
                          let fb = firstBytes(mPt, 1), let mXY = tryParseWire(fb),
                          let pt = pointFromMessage(mXY) else { continue }
                    points.append((posX + pt.0 * w, posY + pt.1 * h))
                }
            } else if firstVarint(m22, 2) != nil {
                // Ellipse: 28-gon aus der Box.
                for k in 0..<28 {
                    let ang = Double(k) * 2 * Double.pi / 28.0
                    points.append((posX + w / 2 + (w / 2) * cos(ang), posY + h / 2 + (h / 2) * sin(ang)))
                }
            } else if let b1 = firstBytes(m22, 1), let m1 = tryParseWire(b1),
                      let rv = firstFixedFloat(m1, 1), rv < 50 {
                points = [(posX, posY), (posX + w, posY), (posX + w, posY + h), (posX, posY + h)]
            }
        }
        if points.isEmpty {
            points = [(posX, posY), (posX + w, posY), (posX + w, posY + h), (posX, posY + h)]
        }
        guard points.count >= 2 else { return nil }
        return ImportedShape(points: points, widthInternal: strokeWidth, colorHex: colorHex,
                             alpha: alpha, fillAlpha: fillAlpha, dashed: dashed, zOrder: 0)
    }

    // MARK: - Text-Elemente (Type 35: Rahmen + LZ4-Rich-Text-Nachricht)

    struct ImportedText {
        var text: String
        var x, y, w, h: Double
        var fontFamily: String
        var fontSizeInternal: Double
        var colorHex: String
        var bold: Bool
        var italic: Bool
        var underline: Bool
        var strikethrough: Bool
        var alignment: Int // 1 left 2 center 3 right
        var isList: Bool
    }

    static func textFrame(msg21: [WireField]) -> (x: Double, y: Double, w: Double, h: Double)? {
        var posX = 0.0
        var posY = 0.0
        if let b20 = firstBytes(msg21, 20), let m20 = tryParseWire(b20),
           let b1 = firstBytes(m20, 1), let mPt = tryParseWire(b1),
           let pt = pointFromMessage(mPt) {
            posX = pt.0
            posY = pt.1
        }
        var w = 0.0
        var h = 0.0
        if let b21 = firstBytes(msg21, 21), let m21 = tryParseWire(b21),
           let b2 = firstBytes(m21, 2), let mSz = tryParseWire(b2) {
            w = Double(firstFixedFloat(mSz, 1) ?? 0)
            h = Double(firstFixedFloat(mSz, 2) ?? 0)
        }
        guard w > 0, h > 0 else { return nil }
        return (posX, posY, w, h)
    }

    static func parseTextElements(record: [WireField]) -> [ImportedText] {
        guard let f21 = firstBytes(record, 21), let msg21 = tryParseWire(f21),
              let frame = textFrame(msg21: msg21) else { return [] }
        // Rich-Text-Nachricht: bv41-Payload in einem Feld der Message 21
        // (oder des Records) entpacken und Items parsen.
        var decMsg: [WireField]? = nil
        func scanForText(_ fieldsList: [WireField], depth: Int) {
            if decMsg != nil || depth > 4 { return }
            for f in fieldsList {
                guard let b = f.bytesValue else { continue }
                if let pos = findMagic(b, [0x62, 0x76, 0x34, 0x31]),
                   let (out, _) = decodeAppleLZ4(Array(b[pos...])),
                   let m = tryParseWire(out) {
                    decMsg = m
                    return
                }
                if let sub = tryParseWire(b) {
                    scanForText(sub, depth: depth + 1)
                    if decMsg != nil { return }
                }
            }
        }
        scanForText(msg21, depth: 0)
        if decMsg == nil { scanForText(record, depth: 0) }
        guard let dec = decMsg else { return [] }
        var result: [ImportedText] = []
        for itemField in dec {
            guard let ib = itemField.bytesValue, let item = tryParseWire(ib),
                  let txt = firstString(item, 1), !txt.isEmpty else { continue }
            var fontName = "Helvetica Neue"
            var fontSize = 14.0
            var colorHex = "#000000"
            var strikethrough = false
            var underline = false
            var italic = false
            var bold = false
            var alignment = 1
            var isList = false
            if let b2 = firstBytes(item, 2), let m2 = tryParseWire(b2) {
                if firstVarint(m2, 1) == 1 { strikethrough = true }
                if firstVarint(m2, 2) == 1 { underline = true }
                if firstVarint(m2, 50) == 1 { italic = true }
                if let fn = firstString(m2, 30), !fn.isEmpty { fontName = fn }
                if let fs = firstFixedFloat(m2, 40), fs > 0 { fontSize = Double(fs) }
                if let bv = firstVarint(m2, 60), bv > 18446744073709551212 { bold = true }
                if fontName.lowercased().contains("bold") { bold = true }
                if let b3 = firstBytes(m2, 3), let cm = tryParseWire(b3) {
                    let r = firstFixedFloat(cm, 1) ?? 0
                    let g = firstFixedFloat(cm, 2) ?? 0
                    let b = firstFixedFloat(cm, 3) ?? 0
                    colorHex = colorFromRGBA(r: r, g: g, b: b)
                }
            }
            if let b3 = firstBytes(item, 3), let m3 = tryParseWire(b3) {
                if fields(m3, 3).first?.bytesValue != nil { isList = true }
                if let ac = firstVarint(m3, 4) { alignment = Int(ac) }
            }
            let displayText = isList ? "• " + txt : txt
            result.append(ImportedText(
                text: displayText, x: frame.x, y: frame.y, w: frame.w, h: frame.h,
                fontFamily: fontName, fontSizeInternal: fontSize, colorHex: colorHex,
                bold: bold, italic: italic, underline: underline, strikethrough: strikethrough,
                alignment: alignment, isList: isList))
        }
        return result
    }

    // MARK: - Bild-Elemente (Feld 7/4 = Attachment-UUID, optional Crop-Record danach)

    struct ImportedImage {
        var attachmentUUID: String
        var x, y, w, h: Double
    }

    static func looksLikeUUID(_ s: String) -> Bool {
        s.count == 36 && s.filter { $0 == "-" }.count == 4
    }

    static func parseImageElements(records: [[WireField]]) -> [ImportedImage] {
        var images: [ImportedImage] = []
        for (i, rec) in records.enumerated() {
            var attUUID: String? = nil
            if let s = firstString(rec, 7), looksLikeUUID(s) { attUUID = s }
            if attUUID == nil, let s = firstString(rec, 4), looksLikeUUID(s) { attUUID = s }
            guard let att = attUUID else { continue }
            if firstVarint(rec, 3) == 1 { continue } // Tombstone (weggezogen)
            var origX = 0.0
            var origY = 0.0
            var origW = 0.0
            var origH = 0.0
            var cx = 0.0
            var cy = 0.0
            var cropW = 0.0
            var cropH = 0.0
            var hasCrop = false
            var foundBox = false
            var candidates: [[WireField]] = [rec]
            if i + 1 < records.count { candidates.append(records[i + 1]) }
            outer: for cand in candidates {
                for f in cand {
                    guard let b = f.bytesValue, let msg = tryParseWire(b) else { continue }
                    if let b2 = firstBytes(msg, 2), let m2 = tryParseWire(b2) {
                        if let bx = firstBytes(m2, 1), let mxy = tryParseWire(bx) {
                            origX = Double(firstFixedFloat(mxy, 1) ?? 0)
                            origY = Double(firstFixedFloat(mxy, 2) ?? 0)
                        }
                        if let bw = firstBytes(m2, 2), let mwh = tryParseWire(bw) {
                            origW = Double(firstFixedFloat(mwh, 1) ?? 0)
                            origH = Double(firstFixedFloat(mwh, 2) ?? 0)
                            if origW > 0 || origH > 0 { foundBox = true }
                        }
                    }
                    if let b3 = firstBytes(msg, 3), let m3 = tryParseWire(b3) {
                        if let bc = firstBytes(m3, 1), let mc = tryParseWire(bc) {
                            cx = Double(firstFixedFloat(mc, 1) ?? 0)
                            cy = Double(firstFixedFloat(mc, 2) ?? 0)
                        }
                        if let bcw = firstBytes(m3, 2), let mcw = tryParseWire(bcw) {
                            cropW = Double(firstFixedFloat(mcw, 1) ?? 0)
                            cropH = Double(firstFixedFloat(mcw, 2) ?? 0)
                            if cropW > 0 && cropH > 0 { hasCrop = true }
                        }
                    }
                    if foundBox { break outer }
                }
            }
            let finalX: Double
            let finalY: Double
            let finalW: Double
            let finalH: Double
            if hasCrop {
                finalW = cropW
                finalH = cropH
                finalX = cx > 0 ? cx - cropW / 2 : origX
                finalY = cy > 0 ? cy - cropH / 2 : origY
            } else {
                finalX = origX
                finalY = origY
                finalW = origW
                finalH = origH
            }
            guard finalW > 0, finalH > 0 else { continue }
            images.append(ImportedImage(attachmentUUID: att, x: finalX, y: finalY, w: finalW, h: finalH))
        }
        return images
    }

    // MARK: - Archiv / Seiten-Assemblierung

    struct Archive {
        let members: [String: Data]

        static func uuidKey(_ u: String) -> String {
            String(u.prefix(32))
        }

        func decodeMemberRecords(_ name: String) -> [[WireField]] {
            guard let data = members[name] else { return [] }
            return GoodNotesImporter.decodeRecords(data)
        }

        /// Gelöschte Seiten (Events Feld 56) als uuidKeys.
        func deletedPageKeys() -> Set<String> {
            var set = Set<String>()
            for rec in decodeMemberRecords("index.events.pb") {
                for f in fields(rec, 56) {
                    guard let b = f.bytesValue, let msg = tryParseWire(b),
                          let s = firstString(msg, 2), looksLikeUUID(s) else { continue }
                    set.insert(Self.uuidKey(s))
                }
            }
            return set
        }

        /// (uuid, memberPath) je Seite aus index.notes.pb (Fallback: notes/*).
        func pageEntries() -> [(uuid: String, path: String)] {
            let deleted = deletedPageKeys()
            var entries: [(uuid: String, path: String)] = []
            for rec in decodeMemberRecords("index.notes.pb") {
                var pUUID = ""
                var pPath = ""
                for f in rec {
                    guard let s = f.stringValue else { continue }
                    if s.hasPrefix("notes/") {
                        pPath = s
                    } else if looksLikeUUID(s) {
                        pUUID = s
                    }
                }
                if !pPath.isEmpty, members[pPath] != nil, !deleted.contains(Self.uuidKey(pUUID)) {
                    entries.append((uuid: pUUID.isEmpty ? String(pPath.dropFirst(6)) : pUUID, path: pPath))
                }
            }
            if entries.isEmpty {
                let noteMembers = members.keys.filter { $0.hasPrefix("notes/") }.sorted()
                for m in noteMembers {
                    entries.append((uuid: String(m.dropFirst(6)), path: m))
                }
            }
            // Reihenfolge aus Events (Feld 54 Erstellung / 55 Neuordnung).
            var orderKeys: [String: (ts: UInt64, key: String)] = [:]
            func recordOrderKey(_ msg: [WireField], pageField: Int, keyField: Int) {
                guard let pageUUID = firstString(msg, pageField), looksLikeUUID(pageUUID),
                      let kb = firstBytes(msg, keyField), let wrapper = tryParseWire(kb),
                      let key = firstString(wrapper, 1) else { return }
                let ts = firstVarint(msg, 14) ?? 0
                let k = Self.uuidKey(pageUUID)
                if let prior = orderKeys[k], prior.ts > ts { return }
                orderKeys[k] = (ts, key)
            }
            for rec in decodeMemberRecords("index.events.pb") {
                for f in fields(rec, 54) {
                    if let b = f.bytesValue, let msg = tryParseWire(b) { recordOrderKey(msg, pageField: 2, keyField: 4) }
                }
                for f in fields(rec, 55) {
                    if let b = f.bytesValue, let msg = tryParseWire(b) { recordOrderKey(msg, pageField: 2, keyField: 3) }
                }
            }
            if !orderKeys.isEmpty {
                let withPos = entries.enumerated().map { (idx: $0.offset, entry: $0.element) }
                let sorted = withPos.sorted { a, b in
                    let ka = orderKeys[Self.uuidKey(a.entry.uuid)]
                    let kb = orderKeys[Self.uuidKey(b.entry.uuid)]
                    switch (ka, kb) {
                    case let (x?, y?): return x.key < y.key
                    case (nil, _?): return false
                    case (_?, nil): return true
                    case (nil, nil): return a.idx < b.idx
                    }
                }
                entries = sorted.map { $0.entry }
            }
            return entries
        }

        /// Attachment-ID → members-Pfad aus index.attachments.pb.
        func attachmentMap() -> [String: String] {
            var map: [String: String] = [:]
            for rec in decodeMemberRecords("index.attachments.pb") {
                var attID = ""
                var attPath = ""
                for f in rec {
                    guard let s = f.stringValue else { continue }
                    if s.hasPrefix("attachments/") {
                        attPath = s
                    } else if looksLikeUUID(s) {
                        attID = s
                    }
                }
                if !attID.isEmpty, !attPath.isEmpty {
                    map[attID] = attPath
                    let key = Self.uuidKey(attID)
                    if map[key] == nil { map[key] = attPath }
                }
            }
            return map
        }

        /// Seiten-Hintergrund (PDF/Bild) je Seite aus den Events auflösen.
        func backgroundByPage(entries: [(uuid: String, path: String)]) -> [String: String] {
            let attMap = attachmentMap()
            var templateToAtt: [String: String] = [:]
            var pageToTemplate: [String: String] = [:]
            var direct: [String: String] = [:]
            for rec in decodeMemberRecords("index.events.pb") {
                for f in fields(rec, 2) {
                    guard let b = f.bytesValue, let msg = tryParseWire(b),
                          let tmpl = firstString(msg, 2), let att = firstString(msg, 4),
                          looksLikeUUID(tmpl), looksLikeUUID(att) else { continue }
                    templateToAtt[tmpl] = att
                }
                for f in fields(rec, 54) {
                    guard let b = f.bytesValue, let msg = tryParseWire(b),
                          let pageUUID = firstString(msg, 2), looksLikeUUID(pageUUID),
                          let b3 = firstBytes(msg, 3), let sub = tryParseWire(b3),
                          let tmpl = firstString(sub, 1) else { continue }
                    pageToTemplate[pageUUID] = tmpl
                }
                var pUUID = ""
                var attID = ""
                for f in rec {
                    guard let s = f.stringValue, looksLikeUUID(s) else { continue }
                    if attMap[s] != nil || attMap[Self.uuidKey(s)] != nil {
                        attID = s
                    } else {
                        pUUID = s
                    }
                }
                if !pUUID.isEmpty, !attID.isEmpty {
                    direct[pUUID] = attMap[attID] ?? attMap[Self.uuidKey(attID)]
                }
            }
            var result: [String: String] = [:]
            for entry in entries {
                var matched: String? = nil
                for (pNode, tmpl) in pageToTemplate {
                    if entry.uuid == pNode || Self.uuidKey(entry.uuid) == Self.uuidKey(pNode) {
                        if let att = templateToAtt[tmpl] {
                            matched = attMap[att] ?? attMap[Self.uuidKey(att)]
                        }
                        break
                    }
                }
                if matched == nil {
                    for (pCand, path) in direct where entry.uuid == pCand || Self.uuidKey(entry.uuid) == Self.uuidKey(pCand) {
                        matched = path
                        break
                    }
                }
                if let matched {
                    result[entry.uuid] = matched
                }
            }
            return result
        }

        func attachmentData(forUUID attID: String) -> Data? {
            let map = attachmentMap()
            let path = map[attID] ?? map[Self.uuidKey(attID)] ?? "attachments/\(attID)"
            return members[path]
        }

        // MARK: Seiten bauen

        func buildPages() -> [NotebookPage] {
            let entries = pageEntries()
            guard !entries.isEmpty else { return [] }
            let backgrounds = backgroundByPage(entries: entries)
            var pages: [NotebookPage] = []
            for entry in entries {
                let page = buildPage(uuid: entry.uuid, path: entry.path, backgroundPath: backgrounds[entry.uuid])
                pages.append(page)
            }
            return pages
        }

        private func buildPage(uuid: String, path: String, backgroundPath: String?) -> NotebookPage {
            let records = decodeMemberRecords(path)
            // Hintergrund: PDF (MediaBox + Rendering) oder Bild.
            var pageWidthPt = 612.0
            var pageHeightPt = 792.0
            var template: PageTemplateDescriptor = .defaultBlankA5
            if let bgPath = backgroundPath, let bgData = members[bgPath] {
                if bgData.count >= 4, bgData[0] == 0x25, bgData[1] == 0x50, bgData[2] == 0x44, bgData[3] == 0x46 {
                    if let provider = CGDataProvider(data: bgData as CFData),
                       let doc = CGPDFDocument(provider), doc.numberOfPages > 0,
                       let pdfPage = doc.page(at: 1) {
                        let box = pdfPage.getBoxRect(.mediaBox)
                        if box.width > 0, box.height > 0 {
                            pageWidthPt = Double(box.width)
                            pageHeightPt = Double(box.height)
                            if let img = renderPDFPage(pdfPage, box: box) {
                                template = .importedPDFPage(mediaBoxPoints: CGSize(width: box.width, height: box.height), image: img)
                            }
                        }
                    } else if let (w, h) = mediaBoxFromBytes(bgData) {
                        pageWidthPt = w
                        pageHeightPt = h
                    }
                } else if let img = UIImage(data: bgData) {
                    template = .importedImage(from: img)
                    pageWidthPt = Double(template.widthMillimeters) * 72.0 / 25.4
                    pageHeightPt = Double(template.heightMillimeters) * 72.0 / 25.4
                }
            }
            let intW = pageWidthPt * 11.0 / 6.0
            let intH = pageHeightPt * 11.0 / 6.0
            func norm(_ x: Double) -> CGFloat { CGFloat(x / intW) }
            func normY(_ y: Double) -> CGFloat { CGFloat(y / intH) }
            func widthMM(_ internalWidth: Double) -> Double {
                min(8.0, max(0.05, internalWidth * (6.0 / 11.0) * 25.4 / 72.0))
            }
            func hexNoHash(_ hex: String) -> String {
                hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            }

            // Metadaten je UUID (gelöscht? z-Order, Typ-Code 25 = Pencil).
            struct Meta { var erased = false; var z = 0; var typeCode: Int? = nil }
            var metas: [String: Meta] = [:]
            for rec in records {
                guard let u = firstString(rec, 1), looksLikeUUID(u) else { continue }
                var m = Meta()
                m.erased = (firstVarint(rec, 3) == 1)
                m.z = Int(firstVarint(rec, 9) ?? 0)
                if let tc = firstVarint(rec, 16) { m.typeCode = Int(tc) }
                metas[u] = m
            }

            var strokes: [ImportedStroke] = []
            var shapes: [ImportedShape] = []
            for rec in records {
                let recUUID = firstString(rec, 1) ?? ""
                let recErased = metas[recUUID]?.erased ?? false
                // Text zuerst (Type35-Shapes mit Text werden unterdrückt).
                let texts = parseTextElements(record: rec)
                // Shape
                if !recErased {
                    var shape: ImportedShape? = nil
                    if texts.isEmpty, let f21 = firstBytes(rec, 21), let msg21 = tryParseWire(f21) {
                        shape = shapeFromType35(msg21: msg21)
                    }
                    if shape == nil {
                        shape = shapeFromField9(record: rec)
                    }
                    if var shape {
                        if let z = metas[recUUID]?.z, z != 0 { shape.zOrder = z }
                        shapes.append(shape)
                    }
                }
                // Striche: alle bv41-Felder (Record + Feld-7-Unter-Nachricht).
                var seen = Set<String>()
                func processFieldBytes(_ val: [UInt8]) {
                    var strokeUUID = recUUID.isEmpty ? "stroke" : recUUID
                    if val.count >= 38, val[0] == 0x0A, val[1] == 0x24,
                       let s = String(bytes: Array(val[2..<38]), encoding: .utf8), looksLikeUUID(s) {
                        strokeUUID = s
                    }
                    if seen.contains(strokeUUID) { return }
                    seen.insert(strokeUUID)
                    let meta = metas[strokeUUID]
                    if meta?.erased == true { return }
                    guard var parsed = parseStrokeField(val) else { return }
                    if let z = meta?.z, z != 0 { parsed.zOrder = z }
                    strokes.append(parsed)
                }
                for f in rec {
                    if let b = f.bytesValue, findMagic(b, [0x62, 0x76, 0x34, 0x31]) != nil {
                        processFieldBytes(b)
                    }
                }
                if let f7 = firstBytes(rec, 7), let outer = tryParseWire(f7) {
                    for sf in outer {
                        if let b = sf.bytesValue, findMagic(b, [0x62, 0x76, 0x34, 0x31]) != nil {
                            processFieldBytes(b)
                        }
                    }
                }
                _ = texts
            }

            // Sortierung wie der Parser: Highlighter unten, dann z-Order.
            strokes.sort { a, b in
                let ah = a.isHighlighter ? 0 : 1
                let bh = b.isHighlighter ? 0 : 1
                if ah != bh { return ah < bh }
                let az = a.zOrder == 0 ? 1 : 0
                let bz = b.zOrder == 0 ? 1 : 0
                if az != bz { return az < bz }
                return a.zOrder < b.zOrder
            }
            shapes.sort { a, b in
                let az = a.zOrder == 0 ? 1 : 0
                let bz = b.zOrder == 0 ? 1 : 0
                if az != bz { return az < bz }
                return a.zOrder < b.zOrder
            }

            var inkStrokes: [InkStroke] = []
            // Shapes zuerst (sie liegen typischerweise unter der Tinte).
            for shape in shapes {
                let samples = shape.points.enumerated().map { (i, p) in
                    StrokeSample(x: Double(norm(p.x)), y: Double(normY(p.y)),
                                 time: Double(i) * 0.008,
                                 force: 0.65,
                                 altitude: 1.35, azimuth: 0)
                }
                guard samples.count >= 2 else { continue }
                var appearance = InkAppearance(color: hexNoHash(shape.colorHex),
                                               widthMM: widthMM(shape.widthInternal),
                                               pattern: shape.dashed ? .dashed : .solid,
                                               kind: "ballpoint")
                appearance.fillOpacity = shape.fillAlpha
                if shape.alpha < 0.99 { appearance.markerOpacity = shape.alpha }
                inkStrokes.append(InkStroke(tool: .fineliner, samples: samples, appearance: appearance))
            }
            for st in strokes {
                let tool: DrawingTool = st.isTape ? .tape : (st.isHighlighter ? .highlighter : (st.isPencil ? .pencil : .fineliner))
                var appearance = InkAppearance(color: hexNoHash(st.colorHex),
                                               widthMM: widthMM(st.widthInternal),
                                               pattern: .solid,
                                               kind: "ballpoint")
                if st.isHighlighter || st.alpha < 0.99 {
                    appearance.markerOpacity = st.alpha
                }
                for group in st.pointGroups {
                    guard group.count >= 1 else { continue }
                    let samples = group.enumerated().map { (i, p) -> StrokeSample in
                        let force: Double
                        if let frc = p.force {
                            force = min(1, max(0.02, frc))
                        } else {
                            force = min(1, max(0.05, p.pressure / max(st.widthInternal, 0.001)))
                        }
                        return StrokeSample(x: Double(norm(p.x)), y: Double(normY(p.y)),
                                            time: Double(i) * 0.008,
                                            force: force,
                                            altitude: p.altitude, azimuth: p.azimuth)
                    }
                    inkStrokes.append(InkStroke(tool: tool, samples: samples, appearance: appearance))
                }
            }
            // Text-Elemente aller Records (zweiter Durchlauf für saubere Reihenfolge).
            for rec in records {
                for t in parseTextElements(record: rec) {
                    let tl = CGPoint(x: norm(t.x), y: normY(t.y))
                    let br = CGPoint(x: norm(t.x + t.w), y: normY(t.y + t.h))
                    let tr = CGPoint(x: br.x, y: tl.y)
                    let bl = CGPoint(x: tl.x, y: br.y)
                    let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
                    var formatting = TextFormatting()
                    formatting.colorHex = hexNoHash(t.colorHex)
                    formatting.fontSize = min(120, max(8, Int((t.fontSizeInternal * 6.0 / 11.0).rounded())))
                    formatting.fontFamily = t.fontFamily.isEmpty ? "Helvetica Neue" : t.fontFamily
                    formatting.isBold = t.bold
                    formatting.isItalic = t.italic
                    formatting.isUnderline = t.underline
                    formatting.isStrikethrough = t.strikethrough
                    formatting.alignment = (t.alignment == 2) ? .center : ((t.alignment == 3) ? .right : .left)
                    let cornerSamples = [tl, tr, br, bl].enumerated().map { (i, p) in
                        StrokeSample(x: Double(p.x), y: Double(p.y), time: Double(i) * 0.008,
                                     force: 0.65, altitude: 1.35, azimuth: 0)
                    }
                    let textStroke = InkStroke(
                        tool: .fineliner, samples: cornerSamples,
                        shape: shape,
                        appearance: InkAppearance(color: hexNoHash(t.colorHex), widthMM: 0.3, kind: "ballpoint"),
                        isText: true,
                        textData: TextBoxData(text: t.text, formatting: formatting))
                    inkStrokes.append(textStroke)
                }
            }
            // Bild-Elemente.
            for img in parseImageElements(records: records) {
                guard let data = attachmentData(forUUID: img.attachmentUUID),
                      let uiImage = UIImage(data: data) else { continue }
                let registered = ImageAssetStore.shared.register(uiImage)
                let tl = CGPoint(x: norm(img.x), y: normY(img.y))
                let br = CGPoint(x: norm(img.x + img.w), y: normY(img.y + img.h))
                let tr = CGPoint(x: br.x, y: tl.y)
                let bl = CGPoint(x: tl.x, y: br.y)
                let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
                var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape,
                                       appearance: InkAppearance(color: "1D1B1C", widthMM: 0.4, kind: "ballpoint"),
                                       isImage: true, imageAssetID: registered.id,
                                       originalImageAssetID: registered.id, imageCropRect: nil)
                stroke.setShape(shape)
                inkStrokes.append(stroke)
            }

            let page = NotebookPage(
                widthMillimeters: template.widthMillimeters,
                heightMillimeters: template.heightMillimeters,
                template: template,
                strokes: inkStrokes)
            return page
        }

        private func renderPDFPage(_ page: CGPDFPage, box: CGRect) -> UIImage? {
            let w = box.width
            let h = box.height
            guard w > 0, h > 0 else { return nil }
            let scale: CGFloat = min(2.0, 2048.0 / max(w, h))
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
            return renderer.image { _ in
                guard let cg = UIGraphicsGetCurrentContext() else { return }
                cg.setFillColor(UIColor.white.cgColor)
                cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
                // PDF-User-Space (Mediabox-Ursprung unten links, y hoch) in
                // den Renderer (Ursprung oben links, y runter) abbilden.
                cg.translateBy(x: 0, y: h)
                cg.scaleBy(x: 1, y: -1)
                cg.translateBy(x: -box.minX, y: -box.minY)
                cg.drawPDFPage(page)
            }
        }

        private func mediaBoxFromBytes(_ data: Data) -> (Double, Double)? {
            // Fallback wie der Parser: /MediaBox [x0 y0 x1 y1] im Rohtext.
            guard let text = String(bytes: [UInt8](data.prefix(1_000_000)), encoding: .isoLatin1) else { return nil }
            guard let range = text.range(of: "/MediaBox") else { return nil }
            let tail = text[range.lowerBound...]
            let nums = tail.split(whereSeparator: { !$0.isNumber && $0 != "." && $0 != "-" })
                .compactMap { Double($0) }.prefix(4)
            guard nums.count == 4 else { return nil }
            let arr = Array(nums)
            return (abs(arr[2] - arr[0]), abs(arr[3] - arr[1]))
        }
    }
}
