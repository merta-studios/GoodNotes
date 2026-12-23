import Compression
import CoreGraphics
import Foundation
import UIKit

// MARK: - V243 (#4): Original-.goodnotes-Archiv → GoodNotes Advanced
//
// Verifiziert gegen `Speicher Beispiel Erweitert.goodnotes` (Schema 35) und die
// rekonstruierte `.goodnotes`-Spezifikation:
//   schema.pb            -> varint Schema-Version
//   index.notes.pb       -> Record-Stream (`<varint len><msg>`), f1 = Seiten-UUID
//   index.events.pb      -> Seitenreihenfolge (f54/f55 + Positions-Key),
//                           Papier-Layer, Canvas-Größe, gelöschte Seiten (f56)
//   notes/<UUID>         -> Header/Body-Record-Paare:
//                           f7 = Handschrift (f2 = Apple-LZ4 `bv41…bv4$` →
//                                `tpl\0` + Typ-Signatur + Punktdaten,
//                                f4 = RGBA, f6 = Translation)
//                           f21 = Textobjekt (f20 Position, f32 LZ4-Läufe)
//                           f1  = Bild (f2 Platzierung, Anhang im Header f7/f4)
//   attachments/<UUID>   -> PDF-Papierhintergründe + JPEG/PNG-Bilder
//
// Koordinaten: 1 PDF-Punkt = 11/6 GoodNotes-Canvas-Einheiten, Origin oben links.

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
        guard data.count >= 22 else { return nil }
        let limit = min(data.count, 65557)
        for i in stride(from: data.count - 22, through: data.count - limit, by: -1) {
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
    func uInt16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        return UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }
    func uInt32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return UInt32(self[offset]) | (UInt32(self[offset + 1]) << 8) |
            (UInt32(self[offset + 2]) << 16) | (UInt32(self[offset + 3]) << 24)
    }
}

// MARK: - Protobuf Wire Format

private enum GNWireValue {
    case varint(UInt64)
    case fixed32(UInt32)
    case fixed64(UInt64)
    case bytes(Data)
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
            case 3, 4:
                continue // Gruppenmarker (in index.*.pb) überspringen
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

    /// `<varint len><message>`-Record-Stream (notes/<UUID>, index.*.pb).
    static func records(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var offset = 0
        var out: [Data] = []
        while offset < bytes.count {
            guard let len = readVarint(bytes, &offset), len > 0,
                  len <= bytes.count - offset else { break }
            out.append(Data(bytes[offset..<(offset + Int(len))]))
            offset += Int(len)
        }
        return out
    }

    static func bytesField(_ fields: [GNField], _ number: Int) -> Data? {
        for f in fields where f.number == number {
            if case .bytes(let b) = f.value { return b }
        }
        return nil
    }

    static func string(_ value: GNWireValue) -> String? {
        guard case .bytes(let data) = value else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Liest einen 32-Bit-IEEE-Float aus den GoodNotes-Protobuf-Feldern
    /// (Wire-Typ 5 `fixed32` oder Wire-Typ 2 mit 4-Byte-Payload).
    static func float(_ value: GNWireValue) -> CGFloat? {
        switch value {
        case .fixed32(let bits):
            return CGFloat(Float(bitPattern: bits))
        case .fixed64(let bits):
            return CGFloat(Float(bitPattern: UInt32(truncatingIfNeeded: bits)))
        case .bytes(let data) where data.count == 4:
            let bits = UInt32(data[data.startIndex]) |
                (UInt32(data[data.startIndex + 1]) << 8) |
                (UInt32(data[data.startIndex + 2]) << 16) |
                (UInt32(data[data.startIndex + 3]) << 24)
            return CGFloat(Float(bitPattern: bits))
        default:
            return nil
        }
    }
}

// MARK: - Apple LZ4 (`bv41…bv4$`) + `tpl\0` Punktdaten

private enum GNLz4 {
    static func decompressFrame(_ blob: Data) -> Data? {
        let bytes = [UInt8](blob)
        var offset = 0
        var out: [UInt8] = []
        while offset + 4 <= bytes.count {
            let magic = String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii)
            if magic == "bv4$" { break }
            if magic == "bv41" {
                guard offset + 12 <= bytes.count else { return nil }
                let dsize = Int(u32(bytes, offset + 4))
                let csize = Int(u32(bytes, offset + 8))
                offset += 12
                guard csize <= bytes.count - offset else { return nil }
                guard let block = decompressBlock(Array(bytes[offset..<(offset + csize)]),
                                                  expected: dsize) else { return nil }
                out.append(contentsOf: block)
                offset += csize
            } else if magic == "bv4-" {
                guard offset + 8 <= bytes.count else { return nil }
                let dsize = Int(u32(bytes, offset + 4))
                offset += 8
                guard dsize <= bytes.count - offset else { return nil }
                out.append(contentsOf: bytes[offset..<(offset + dsize)])
                offset += dsize
            } else {
                return nil
            }
        }
        return out.isEmpty ? nil : Data(out)
    }

    static func u32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | (UInt32(bytes[at + 1]) << 8) |
        (UInt32(bytes[at + 2]) << 16) | (UInt32(bytes[at + 3]) << 24)
    }

    private static func decompressBlock(_ src: [UInt8], expected: Int) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(expected)
        var i = 0
        let n = src.count
        while i < n {
            let token = src[i]; i += 1
            var litLen = Int(token >> 4)
            if litLen == 15 {
                while i < n {
                    let b = Int(src[i]); i += 1
                    litLen += b
                    if b != 255 { break }
                }
            }
            guard i + litLen <= n else { return nil }
            out.append(contentsOf: src[i..<(i + litLen)])
            i += litLen
            if i >= n { break }
            guard i + 2 <= n else { return nil }
            let offset = Int(src[i]) | (Int(src[i + 1]) << 8)
            i += 2
            guard offset > 0, offset <= out.count else { return nil }
            var matchLen = Int(token & 0x0F)
            if matchLen == 15 {
                while i < n {
                    let b = Int(src[i]); i += 1
                    matchLen += b
                    if b != 255 { break }
                }
            }
            matchLen += 4
            let start = out.count - offset
            for j in 0..<matchLen { out.append(out[start + j]) }
        }
        return out.count == expected ? out : nil
    }
}

/// Liest die selbstbeschreibenden `tpl\0`-Container zu echten Punktribbons.
private enum GNTemplate {
    struct Point3 { var x: CGFloat; var y: CGFloat; var w: CGFloat }
    struct Decoded { var subpaths: [[Point3]]; var kind: String }

    private enum T { case u16, f32, array([T]), tuple([T]) }

    static func decode(_ raw: Data) -> Decoded? {
        let bytes = [UInt8](raw)
        guard bytes.count >= 12, bytes[0] == 0x74, bytes[1] == 0x70,
              bytes[2] == 0x6c, bytes[3] == 0 else { return nil }
        var end = 8
        while end < bytes.count, bytes[end] != 0 { end += 1 }
        guard end < bytes.count,
              let sig = String(bytes: bytes[8..<end], encoding: .ascii),
              let parsed = parseSignature(sig, 0), parsed.next == sig.count else { return nil }
        guard let vals = readValues(bytes, parsed.types, end + 1)?.values else { return nil }

        if sig.hasPrefix("vA(v)A(u)A(u)") {
            guard vals.count >= 4, let flags = ints(vals[1]),
                  let starts = floats(vals[2]), let segs = floats(vals[3]) else { return nil }
            return pressure(flags: flags, starts: starts, segs: segs, defaultR: nil)
        }
        if sig.hasPrefix("vuA(v)A(u)A(u)") {
            guard vals.count >= 5, let flags = ints(vals[2]),
                  let starts = floats(vals[3]), let segs = floats(vals[4]) else { return nil }
            let defR = (vals[1] as? CGFloat) ?? 3.5
            return pressure(flags: flags, starts: starts, segs: segs, defaultR: defR)
        }
        if sig.hasPrefix("vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))") {
            // Bleistift: [version, width, flags, starts{5}, segs{11}]
            guard vals.count >= 5, let flags = ints(vals[2]),
                  let starts = pencils5(vals[3]), let segs = pencils11(vals[4]) else { return nil }
            let w = ((vals[1] as? CGFloat) ?? 5) * (11.0 / 12.0)
            func pt(_ x: CGFloat, _ y: CGFloat, _ azi: CGFloat, _ alt: CGFloat) -> Point3 {
                let clamped = min(max(alt, 0.51), CGFloat.pi / 2)
                let cot = 1.0 / tan(clamped)
                let factor = 1.0 + 1.27 * (cot * cot - 1.0 / 3.0)
                return Point3(x: x, y: y, w: w * factor)
            }
            return assemble(flags: flags,
                            moves: starts.map { pt($0.0, $0.1, $0.2, $0.3) },
                            quads: segs.map { (pt($0.1, $0.2, $0.3, $0.4),
                                              pt($0.6, $0.7, $0.8, $0.9)) },
                            kind: "pencil")
        }
        if sig.hasPrefix("vuA(v)A(S(uu))A(S(uuuu))") {
            guard vals.count >= 5, let flags = ints(vals[2]),
                  let starts = pairs(vals[3]), let segs = quads4(vals[4]) else { return nil }
            let w = ((vals[1] as? CGFloat) ?? 5) * (11.0 / 12.0)
            return assemble(flags: flags,
                            moves: starts.map { Point3(x: $0.0, y: $0.1, w: w) },
                            quads: segs.map { (Point3(x: $0.0, y: $0.1, w: w),
                                              Point3(x: $0.2, y: $0.3, w: w)) },
                            kind: "uniform")
        }
        return nil
    }

    private static func pressure(flags: [Int], starts: [CGFloat], segs: [CGFloat],
                                 defaultR: CGFloat?) -> Decoded? {
        let newer = defaultR != nil
        var moves: [Point3] = []
        var quads: [(Point3, Point3)] = []
        var si = 0, gi = 0
        for flag in flags {
            let extra = (flag & 4) != 0
            let own = !newer || (flag & 2) != 0
            if flag & 1 == 0 {
                if newer {
                    guard si + 2 <= starts.count else { return nil }
                    let r = own ? (si + 2 < starts.count ? starts[si + 2] : defaultR!) : defaultR!
                    moves.append(Point3(x: starts[si], y: starts[si + 1], w: 2 * r))
                    si += (own ? 3 : 2) + (extra ? 1 : 0)
                } else {
                    guard si + 3 <= starts.count else { return nil }
                    moves.append(Point3(x: starts[si], y: starts[si + 1], w: 2 * starts[si + 2]))
                    si += 3 + (extra ? 1 : 0)
                }
            } else {
                let need = newer ? (own ? 6 : 4) : 6
                guard gi + need <= segs.count else { return nil }
                let cx = segs[gi], cy = segs[gi + 1]
                let cr: CGFloat, ex: CGFloat, ey: CGFloat, er: CGFloat
                if newer {
                    ex = segs[gi + 2]; ey = segs[gi + 3]
                    cr = own ? segs[gi + 4] : defaultR!
                    er = own ? segs[gi + 5] : defaultR!
                } else {
                    cr = segs[gi + 2]; ex = segs[gi + 3]; ey = segs[gi + 4]; er = segs[gi + 5]
                }
                quads.append((Point3(x: cx, y: cy, w: 2 * cr),
                              Point3(x: ex, y: ey, w: 2 * er)))
                gi += need + (extra ? 3 : 0)
            }
        }
        return assemble(flags: flags, moves: moves, quads: quads, kind: "pressure")
    }

    private static func assemble(flags: [Int], moves: [Point3],
                                 quads: [(Point3, Point3)], kind: String) -> Decoded? {
        var paths: [[Point3]] = []
        var mi = 0, qi = 0
        for flag in flags {
            if flag & 1 == 0 {
                guard mi < moves.count else { return nil }
                paths.append([moves[mi]]); mi += 1
            } else {
                guard qi < quads.count, !paths.isEmpty else { return nil }
                let (c, e) = quads[qi]; qi += 1
                let p0 = paths[paths.count - 1].last ?? c
                for k in 1...4 {
                    let t = CGFloat(k) / 4
                    let a = (1 - t) * (1 - t), b = 2 * (1 - t) * t, d = t * t
                    paths[paths.count - 1].append(Point3(
                        x: a * p0.x + b * c.x + d * e.x,
                        y: a * p0.y + b * c.y + d * e.y,
                        w: a * p0.w + b * c.w + d * e.w))
                }
            }
        }
        let flat = paths.flatMap { $0 }
        return flat.isEmpty ? nil : Decoded(subpaths: paths, kind: kind)
    }

    private static func parseSignature(_ sig: String, _ start: Int) -> (types: [T], next: Int)? {
        var out: [T] = []
        var i = start
        while i < sig.count {
            let c = sig[sig.index(sig.startIndex, offsetBy: i)]
            if c == "A" || c == "S" {
                guard i + 1 < sig.count,
                      sig[sig.index(sig.startIndex, offsetBy: i + 1)] == "(" else { return nil }
                guard let sub = parseSignature(sig, i + 2) else { return nil }
                out.append(c == "A" ? .array(sub.types) : .tuple(sub.types))
                i = sub.next
            } else if c == ")" {
                return (out, i + 1)
            } else if c == "v" {
                out.append(.u16); i += 1
            } else if c == "u" || c == "f" {
                out.append(.f32); i += 1
            } else {
                return nil
            }
        }
        return (out, i)
    }

    private static func readValues(_ bytes: [UInt8], _ types: [T], _ off: Int) -> (values: [Any], next: Int)? {
        var offset = off
        var out: [Any] = []
        for t in types {
            switch t {
            case .u16:
                guard offset + 2 <= bytes.count else { return nil }
                out.append(Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8))
                offset += 2
            case .f32:
                guard offset + 4 <= bytes.count else { return nil }
                let bits = UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) |
                    (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
                out.append(CGFloat(Float(bitPattern: bits)))
                offset += 4
            case .tuple(let sub):
                guard let v = readValues(bytes, sub, offset) else { return nil }
                out.append(v.values)
                offset = v.next
            case .array(let sub):
                guard offset + 4 <= bytes.count else { return nil }
                let count = Int(GNLz4.u32(bytes, offset))
                offset += 4
                guard count <= 100_000 else { return nil }
                var arr: [[Any]] = []
                arr.reserveCapacity(min(count, 4096))
                for _ in 0..<count {
                    guard let v = readValues(bytes, sub, offset) else { return nil }
                    arr.append(v.values)
                    offset = v.next
                }
                out.append(arr)
            }
        }
        return (out, offset)
    }

    private static func pencils5(_ any: Any) -> [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]? {
        guard let rows = any as? [[Any]] else { return nil }
        var out: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = []
        for r in rows where r.count >= 5 {
            guard let a = r[0] as? CGFloat, let b = r[1] as? CGFloat,
                  let c = r[2] as? CGFloat, let d = r[3] as? CGFloat,
                  let e = r[4] as? CGFloat else { return nil }
            out.append((a, b, c, d, e))
        }
        return out
    }
    private static func pencils11(_ any: Any) -> [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat,
                                                   CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]? {
        guard let rows = any as? [[Any]] else { return nil }
        var out: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat,
                   CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = []
        for r in rows where r.count >= 11 {
            guard let a = r[0] as? CGFloat, let b = r[1] as? CGFloat,
                  let c = r[2] as? CGFloat, let d = r[3] as? CGFloat,
                  let e = r[4] as? CGFloat, let f = r[5] as? CGFloat,
                  let g = r[6] as? CGFloat, let h = r[7] as? CGFloat,
                  let i = r[8] as? CGFloat, let j = r[9] as? CGFloat,
                  let k = r[10] as? CGFloat else { return nil }
            out.append((a, b, c, d, e, f, g, h, i, j, k))
        }
        return out
    }

    private static func ints(_ any: Any) -> [Int]? { (any as? [Any])?.compactMap { $0 as? Int } }
    private static func floats(_ any: Any) -> [CGFloat]? { (any as? [Any])?.compactMap { $0 as? CGFloat } }
    private static func pairs(_ any: Any) -> [(CGFloat, CGFloat)]? {
        guard let rows = any as? [[Any]] else { return nil }
        var out: [(CGFloat, CGFloat)] = []
        for r in rows where r.count >= 2 {
            guard let x = r[0] as? CGFloat, let y = r[1] as? CGFloat else { return nil }
            out.append((x, y))
        }
        return out
    }
    private static func quads4(_ any: Any) -> [(CGFloat, CGFloat, CGFloat, CGFloat)]? {
        guard let rows = any as? [[Any]] else { return nil }
        var out: [(CGFloat, CGFloat, CGFloat, CGFloat)] = []
        for r in rows where r.count >= 4 {
            guard let a = r[0] as? CGFloat, let b = r[1] as? CGFloat,
                  let c = r[2] as? CGFloat, let d = r[3] as? CGFloat else { return nil }
            out.append((a, b, c, d))
        }
        return out
    }
}

// MARK: - Öffentlicher Importer

enum GoodNotesArchiveImporter {
    /// 1 PDF-Punkt = 11/6 GoodNotes-Canvas-Einheiten.
    private static let unitsPerPoint: CGFloat = 11.0 / 6.0
    /// Unsere Referenzbreite (720 pt in 720 Referenz-Einheiten = 1:1 zu PDF-Punkten).
    private static let refWidth: CGFloat = 720
    private static let uuidPattern = try! NSRegularExpression(
        pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

    static func isGoodNotesArchive(_ data: Data) -> Bool {
        guard let zip = GNZIPReader(data: data) else { return false }
        return zip.entries["schema.pb"] != nil || zip.entries["index.notes.pb"] != nil
    }

    /// Reine Erkennung für das Import-Fenster: gültiges ZIP + echte Seiten?
    static func pageCount(in data: Data) -> Int? {
        guard let zip = GNZIPReader(data: data), isGoodNotesArchive(data) else { return nil }
        let ids = orderedPageMembers(in: zip)
        return ids.isEmpty ? nil : max(1, ids.count)
    }

    static func pageCount(at url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return pageCount(in: data)
    }

    /// Konvertiert ein Original-`.goodnotes`-Archiv in echte App-Seiten.
    static func pages(from url: URL,
                      progress: ((Float, String) -> Void)? = nil,
                      isCancelled: (() -> Bool)? = nil) -> [NotebookPage] {
        guard let data = try? Data(contentsOf: url),
              let zip = GNZIPReader(data: data) else { return [] }
        return pages(in: zip, progress: progress, isCancelled: isCancelled)
    }

    /// Erster eingebetteter Bildanhang (nur für Bild-Import, nicht für .goodnotes).
    static func firstAttachmentImage(from url: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: url),
              let zip = GNZIPReader(data: data) else { return nil }
        for (name, _) in zip.entries where name.hasPrefix("attachments/") {
            if let imgData = zip.extract(name), let img = UIImage(data: imgData) { return img }
        }
        return nil
    }

    static func advancedFile(from url: URL) -> GodNotesAdvancedFile? {
        let pages = pages(from: url)
        guard !pages.isEmpty else { return nil }
        return GodNotesAdvancedFile(pages: pages)
    }

    // MARK: Seitenreihenfolge & Metadaten aus index.events.pb

    private struct PageMeta {
        var member: String
        var canvasWidth: CGFloat?
        var canvasHeight: CGFloat?
        var paper: String?
        var paperPage: Int = 0
    }

    private static func orderedPageMembers(in zip: GNZIPReader) -> [String] {
        let memberNames = zip.entries.keys.filter { $0.hasPrefix("notes/") }
        let eventsData = zip.extract("index.events.pb") ?? Data()
        let events = GNProtobuf.records(eventsData).map { GNProtobuf.fields($0) }

        // 1) Papier-Layer-Info: f1 = Layer-UUID, f2 = Info (f4 Papier, f5 1-basierte
        //    PDF-Seite, f8 Canvas {1: w, 2: h}).
        var layerInfo: [String: (paper: String?, w: CGFloat?, h: CGFloat?, page: Int)] = [:]
        for top in events {
            guard let layer = uuidString(GNProtobuf.bytesField(top, 1)),
                  let info = GNProtobuf.bytesField(top, 2) else { continue }
            let inf = GNProtobuf.fields(info)
            var paper = uuidString(GNProtobuf.bytesField(inf, 4))
            var page = 0
            if case .varint(let v)? = inf.first(where: { $0.number == 5 })?.value, v >= 1 {
                page = Int(v) - 1
            }
            var cw: CGFloat?, ch: CGFloat?
            if let c = GNProtobuf.bytesField(inf, 8) {
                let cf = GNProtobuf.fields(c)
                if case .fixed32(let w)? = cf.first(where: { $0.number == 1 })?.value { cw = CGFloat(Float(bitPattern: w)) }
                if case .fixed32(let h)? = cf.first(where: { $0.number == 2 })?.value { ch = CGFloat(Float(bitPattern: h)) }
            }
            if cw != nil || paper != nil {
                let prev = layerInfo[layer]
                let newPaper = paper ?? prev?.paper
                let newPage = paper != nil ? page : (prev?.page ?? 0)
                let newW = cw ?? prev?.w
                let newH = ch ?? prev?.h
                layerInfo[layer] = (newPaper, newW, newH, newPage)
            }
        }
        // Papier-UUID → Attachments-Dateiname (f1 Paper, f6.f2 Attachment)
        var paperMap: [String: String] = [:]
        for top in events {
            guard let paper = uuidString(GNProtobuf.bytesField(top, 1)),
                  let f6 = GNProtobuf.bytesField(top, 6),
                  let att = uuidString(GNProtobuf.bytesField(GNProtobuf.fields(f6), 2)) else { continue }
            paperMap[paper] = att
        }
        // 2) Seiten (f54 create, f3 Layer-Reassign, f55 Move; f56 = gelöscht).
        var created: [String] = []
        var layerByPage: [String: (Int, Data)] = [:]
        var positionByPage: [String: (Int, Data)] = [:]
        var deleted: Set<String> = []
        let byPrefix = Dictionary(uniqueKeysWithValues: memberNames.map { (String($0.dropFirst("notes/".count).prefix(32)), $0) })

        func setVersioned(_ dict: inout [String: (Int, Data)], page: String, msg: Data?) {
            guard let msg else { return }
            let f = GNProtobuf.fields(msg)
            guard let value = GNProtobuf.bytesField(f, 1), !value.isEmpty else { return }
            var version = 0
            if let vmsg = GNProtobuf.bytesField(f, 2),
               case .varint(let v)? = GNProtobuf.fields(vmsg).first(where: { $0.number == 1 })?.value {
                version = Int(v)
            }
            if version >= (dict[page]?.0 ?? -1) { dict[page] = (version, value) }
        }
        for top in events {
            if top.contains(where: { $0.number == 56 }),
               let id = uuidString(GNProtobuf.bytesField(top, 1)) {
                deleted.insert(String(id.prefix(32)))
            }
            for op in [54, 3, 55] {
                guard let body = GNProtobuf.bytesField(top, op) else { continue }
                let bf = GNProtobuf.fields(body)
                guard let page = uuidString(GNProtobuf.bytesField(bf, 2)) else { continue }
                let key = String(page.prefix(32))
                if op == 54 { created.append(key) }
                if op == 54 || op == 3 {
                    setVersioned(&layerByPage, page: key, msg: GNProtobuf.bytesField(bf, 3))
                }
                if op == 54 {
                    setVersioned(&positionByPage, page: key, msg: GNProtobuf.bytesField(bf, 4))
                } else if op == 55 {
                    // f55 Move trägt den neuen Positions-Key in f3.
                    setVersioned(&positionByPage, page: key, msg: GNProtobuf.bytesField(bf, 3))
                }
            }
        }
        var metas: [PageMeta] = []
        for key in created where !deleted.contains(key) {
            guard let member = byPrefix[key] else { continue }
            var meta = PageMeta(member: member)
            if let layer = uuidString(layerByPage[key]?.1),
               let info = layerInfo[layer] {
                meta.canvasWidth = info.w
                meta.canvasHeight = info.h
                meta.paper = info.paper.map { paperMap[$0] ?? $0 }
                meta.paperPage = info.page
            }
            metas.append(meta)
        }
        if !metas.isEmpty {
            metas.sort { (a, b) in
                let ka = positionByPage[String(a.member.dropFirst("notes/".count).prefix(32))]?.1 ?? Data()
                let kb = positionByPage[String(b.member.dropFirst("notes/".count).prefix(32))]?.1 ?? Data()
                return ka.lexicographicallyPrecedes(kb)
            }
            return metas.map { $0.member }
        }
        // Fallback: index.notes.pb Record-Reihenfolge
        var ordered: [String] = []
        if let index = zip.extract("index.notes.pb") {
            for rec in GNProtobuf.records(index) {
                if let id = uuidString(GNProtobuf.bytesField(GNProtobuf.fields(rec), 1)),
                   zip.entries["notes/" + id] != nil, !ordered.contains("notes/" + id) {
                    ordered.append("notes/" + id)
                }
            }
        }
        for name in memberNames.sorted() where !ordered.contains(name) { ordered.append(name) }
        return ordered
    }

    private static func uuidString(_ data: Data?) -> String? {
        guard let data else { return nil }
        let text = String(data: data, encoding: .ascii) ?? ""
        let ns = text as NSString
        guard let match = uuidPattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return ns.substring(with: match.range).uppercased()
    }

    // MARK: Seiten-Konvertierung

    private static func pages(in zip: GNZIPReader,
                              progress: ((Float, String) -> Void)?,
                              isCancelled: (() -> Bool)?) -> [NotebookPage] {
        let members = orderedPageMembers(in: zip)
        guard !members.isEmpty else { return [] }
        var result: [NotebookPage] = []
        for (idx, member) in members.enumerated() {
            if isCancelled?() == true { return [] }
            progress?(Float(idx) / Float(members.count), "Seite \(idx + 1) von \(members.count)…")
            let pageData = zip.extract(member) ?? Data()
            // Canvas-Größe aus den echten Seiten-Metadaten (`index.events.pb`).
            let canvasW = zip.extract("index.events.pb").flatMap { eventsCanvasWidth($0, member: member) }
                ?? 760.235
            let scale = refWidth / (canvasW * unitsPerPoint)
            let canvasH = zip.extract("index.events.pb").flatMap { eventsCanvasHeight($0, member: member) }
                ?? (1077.0)
            let pageHeightRef = canvasH * unitsPerPoint * scale
            let strokes = pageObjects(from: pageData, zip: zip,
                                      unitsToRef: scale * unitsPerPoint,
                                      pageHeightRef: pageHeightRef)
            result.append(NotebookPage(strokes: strokes, template: .defaultBlankA5))
        }
        progress?(1, "Fertig")
        return result
    }

    /// Liest die Canvas-Breite (und -Höhe) des Layers der jeweiligen Seite aus
    /// `index.events.pb`, damit jede Seite im richtigen Seitenformat erscheint.
    private static func eventsCanvasWidth(_ data: Data, member: String) -> CGFloat? {
        metaForMember(data, member: member)?.0
    }
    private static func eventsCanvasHeight(_ data: Data, member: String) -> CGFloat? {
        metaForMember(data, member: member)?.1
    }
    private static func metaForMember(_ data: Data, member: String) -> (CGFloat, CGFloat)? {
        let events = GNProtobuf.records(data).map { GNProtobuf.fields($0) }
        let prefix = String(member.dropFirst("notes/".count).prefix(32))
        var layer: String?
        for top in events {
            for op in [54, 3] {
                guard let body = GNProtobuf.bytesField(top, op) else { continue }
                let bf = GNProtobuf.fields(body)
                if let page = uuidString(GNProtobuf.bytesField(bf, 2)),
                   String(page.prefix(32)) == prefix,
                   let l = uuidString(GNProtobuf.bytesField(bf, 3)) { layer = l }
            }
        }
        guard let layer else { return nil }
        for top in events {
            guard let u = uuidString(GNProtobuf.bytesField(top, 1)), u == layer,
                  let info = GNProtobuf.bytesField(top, 2),
                  let c = GNProtobuf.bytesField(GNProtobuf.fields(info), 8) else { continue }
            let cf = GNProtobuf.fields(c)
            guard case .fixed32(let w)? = cf.first(where: { $0.number == 1 })?.value,
                  case .fixed32(let h)? = cf.first(where: { $0.number == 2 })?.value else { continue }
            let cw = CGFloat(Float(bitPattern: w)), ch = CGFloat(Float(bitPattern: h))
            if cw > 100, ch > 100 { return (cw, ch) }
        }
        return nil
    }

    // MARK: Objekte einer Seite

    private struct GNObject {
        let kind: Int
        let body: Data
        let fields: [GNField]
        let header: [GNField]
        let deleted: Bool
    }

    private static func pageObjects(from data: Data, zip: GNZIPReader,
                                     unitsToRef: CGFloat,
                                     pageHeightRef: CGFloat) -> [InkStroke] {
        let records = GNProtobuf.records(data)
        var objects: [GNObject] = []
        var pendingHeader: [GNField]? = nil
        for rec in records {
            let top = GNProtobuf.fields(rec)
            if top.count == 1, let single = top.first,
               case .bytes(let body) = single.value {
                let bf = GNProtobuf.fields(body)
                let hdr = pendingHeader ?? []
                pendingHeader = nil
                let deleted: Bool = {
                    if case .varint(let v)? = hdr.first(where: { $0.number == 3 })?.value { return v == 1 }
                    if case .varint(let v)? = bf.first(where: { $0.number == 14 })?.value { return v == 1 }
                    return false
                }()
                objects.append(GNObject(kind: single.number, body: body,
                                        fields: bf, header: hdr, deleted: deleted))
            } else {
                pendingHeader = top
            }
        }

        var strokes: [InkStroke] = []
        // Paint order: wie im Original (Objekte später in der Datei liegen über
        // früheren — die Liste wird am Ende in Zeichenreihenfolge zurückgegeben).
        for obj in objects where !obj.deleted {
            switch obj.kind {
            case 7: // Handschrift / Vektorform
                strokes.append(contentsOf: inkStrokes(obj.fields, unitsToRef: unitsToRef))
            case 21: // Textobjekt
                if let text = textStroke(obj.body, unitsToRef: unitsToRef,
                                         pageHeightRef: pageHeightRef) {
                    strokes.append(text)
                }
            case 1: // Bildanhang
                if let image = imageStroke(obj, zip: zip, unitsToRef: unitsToRef) {
                    strokes.append(image)
                }
            default: break
            }
        }
        return strokes
    }

    private static func rgba(_ data: Data?) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
        guard let data else { return nil }
        var c: [CGFloat] = [0, 0, 0, 1]
        for f in GNProtobuf.fields(data) where (1...4).contains(f.number) {
            if let v = GNProtobuf.float(f.value) { c[f.number - 1] = v }
        }
        return (c[0], c[1], c[2], c[3])
    }

    private static func pointXY(_ data: Data?) -> (CGFloat, CGFloat)? {
        guard let data else { return nil }
        let f = GNProtobuf.fields(data)
        guard case .fixed32(let xb)? = f.first(where: { $0.number == 1 })?.value,
              case .fixed32(let yb)? = f.first(where: { $0.number == 2 })?.value else { return nil }
        return (CGFloat(Float(bitPattern: xb)), CGFloat(Float(bitPattern: yb)))
    }

    private static func inkStrokes(_ fields: [GNField], unitsToRef: CGFloat) -> [InkStroke] {
        guard let blob = GNProtobuf.bytesField(fields, 2),
              let raw = GNLz4.decompressFrame(blob),
              let decoded = GNTemplate.decode(raw) else { return [] }
        let color = rgba(GNProtobuf.bytesField(fields, 4)) ?? (0, 0, 0, 1)
        let offset = pointXY(GNProtobuf.bytesField(fields, 6)) ?? (0, 0)
        let hex = String(format: "%02X%02X%02X",
                         max(0, min(255, Int(round(color.r * 255)))),
                         max(0, min(255, Int(round(color.g * 255)))),
                         max(0, min(255, Int(round(color.b * 255)))))
        var result: [InkStroke] = []
        for path in decoded.subpaths where path.count >= 2 {
            let peakWidth = path.reduce(CGFloat(0)) { max($0, $1.w) }
            let samples = path.map { p -> StrokeSample in
                let rx = (p.x + offset.0) * unitsToRef
                let ry = (p.y + offset.1) * unitsToRef
                return StrokeSample(x: Double(rx / refWidth),
                                    y: Double(ry / refWidth),
                                    time: 0,
                                    force: peakWidth > 0 ? min(1.0, max(0.08, p.w / peakWidth)) : 0.5,
                                    altitude: .pi / 3, azimuth: 0, roll: 0)
            }
            // Druckbreite über `widthMM`, nicht über `roll` (das ist die Nib-Rotation).
            let widthRef = peakWidth * unitsToRef
            // Unsere Pinselbreite wird in mm über `widthMM` auf die Seite skaliert:
            // 720 Referenz-Einheiten = 148 mm → 1 mm ≈ 4,8649 Referenz-Einheiten.
            let widthMM = max(0.15, min(12.0, Double(widthRef / (InkGeometry.pageWidthMM / 148.0))))
            var appearance = InkAppearance()
            appearance.color = hex
            appearance.widthMM = widthMM
            appearance.kind = decoded.kind == "pressure" ? "fountain" : "ballpoint"
            appearance.markerOpacity = max(0.05, min(1.0, Double(color.a)))
            result.append(InkStroke(tool: .fineliner, samples: samples, appearance: appearance))
        }
        return result
    }

    private static func textStroke(_ body: Data, unitsToRef: CGFloat,
                                   pageHeightRef: CGFloat) -> InkStroke? {
        let f = GNProtobuf.fields(body)
        guard let f20 = GNProtobuf.bytesField(f, 20),
              let origin = pointXY(GNProtobuf.bytesField(GNProtobuf.fields(f20), 1)),
              let f32 = GNProtobuf.bytesField(f, 32) else { return nil }
        let cf = GNProtobuf.fields(f32)
        guard let container = GNProtobuf.bytesField(cf, 1),
              let blob = GNProtobuf.bytesField(GNProtobuf.fields(container), 2),
              let raw = GNLz4.decompressFrame(blob) ?? (blob.count > 4 && blob[0] == 0x0a ? blob : nil)
        else { return nil }
        let inset = GNProtobuf.fields(GNProtobuf.bytesField(cf, 10) ?? Data())
        let insetTop = floatOf(inset, 1) ?? 0
        let insetLeft = floatOf(inset, 2) ?? 0
        var plain = ""
        var fontSize: CGFloat = 24 * unitsPerPoint
        if let defaults = GNProtobuf.bytesField(cf, 5),
           let defAttr = GNProtobuf.bytesField(GNProtobuf.fields(defaults), 1),
           let sz = floatOf(GNProtobuf.fields(defAttr), 40), sz > 0 {
            fontSize = sz * unitsPerPoint
        }
        var colorHex = "1D1B1C"
        var isBold = false, isItalic = false
        for runField in GNProtobuf.fields(raw) where runField.number == 1 {
            guard case .bytes(let runBytes) = runField.value else { continue }
            let rf = GNProtobuf.fields(runBytes)
            guard case .bytes(let textData)? = rf.first(where: { $0.number == 1 })?.value,
                  let text = String(data: textData, encoding: .utf8) else { continue }
            plain += text
            if let attr = GNProtobuf.bytesField(rf, 2) {
                let af = GNProtobuf.fields(attr)
                if let sz = floatOf(af, 40), sz > 0 { fontSize = sz * unitsPerPoint }
                if let c = rgba(GNProtobuf.bytesField(af, 3)) {
                    colorHex = String(format: "%02X%02X%02X",
                                      max(0, min(255, Int(round(c.r * 255)))),
                                      max(0, min(255, Int(round(c.g * 255)))),
                                      max(0, min(255, Int(round(c.b * 255)))))
                }
                if case .varint(let w)? = af.first(where: { $0.number == 60 })?.value {
                    let signed = w >= (1 << 63) ? Int64(bitPattern: w) : Int64(w)
                    isBold = signed > -60 && signed != -404
                }
                if case .varint(let it)? = af.first(where: { $0.number == 50 })?.value { isItalic = it != 0 }
            }
        }
        let clean = plain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let size = pointXY(GNProtobuf.bytesField(cf, 2)) ?? (300 * unitsPerPoint, 26 * unitsPerPoint)
        let xRef = (origin.0 + insetLeft) * unitsToRef
        let yRef = (origin.1 + insetTop) * unitsToRef
        let wRef = max(60, min(refWidth * 0.94, size.0 * unitsToRef))
        let hRef = max(36, min(pageHeightRef * 0.94, size.1 * unitsToRef))
        let rect = normalizedRect(CGRect(x: xRef, y: yRef, width: wRef, height: hRef),
                                  pageHeightRef: pageHeightRef)
        var fmt = TextFormatting(colorHex: colorHex,
                                 fontSize: Int(max(10, min(96, round(fontSize)))),
                                 fontFamily: "Helvetica Neue")
        fmt.isBold = isBold
        fmt.isItalic = isItalic
        return TextBoxGeometry.make(rect: rect, data: TextBoxData(text: clean, formatting: fmt))
    }

    private static func imageStroke(_ obj: GNObject, zip: GNZIPReader,
                                     unitsToRef: CGFloat) -> InkStroke? {
        let candidates = [7, 4].compactMap { uuidString(GNProtobuf.bytesField(obj.header, $0)) }
        var image: UIImage?
        for id in candidates {
            if let data = zip.extract("attachments/" + id), let img = UIImage(data: data) {
                image = img; break
            }
        }
        guard let image else { return nil }
        let body = GNProtobuf.fields(obj.body)
        guard let f2 = GNProtobuf.bytesField(body, 2) else { return nil }
        let matrix = GNProtobuf.fields(f2)
        guard let topLeft = pointXY(GNProtobuf.bytesField(matrix, 1)),
              let size = pointXY(GNProtobuf.bytesField(matrix, 2)),
              size.0 > 1, size.1 > 1 else { return nil }
        let registered = ImageAssetStore.shared.register(image)
        let tl = CGPoint(x: topLeft.0 * unitsToRef / refWidth,
                         y: topLeft.1 * unitsToRef / refWidth)
        let br = CGPoint(x: (topLeft.0 + size.0) * unitsToRef / refWidth,
                         y: (topLeft.1 + size.1) * unitsToRef / refWidth)
        let tr = CGPoint(x: br.x, y: tl.y)
        let bl = CGPoint(x: tl.x, y: br.y)
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var stroke = InkStroke(tool: .fineliner, samples: [], shape: shape,
                               isImage: true, imageAssetID: registered.id,
                               originalImageAssetID: registered.id,
                               imageCropRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        stroke.setShape(shape)
        return stroke
    }

    private static func floatOf(_ fields: [GNField], _ number: Int) -> CGFloat? {
        for f in fields where f.number == number { return GNProtobuf.float(f.value) }
        return nil
    }

    private static func normalizedRect(_ rect: CGRect, pageHeightRef: CGFloat) -> CGRect {
        // X wird auf 720 Referenzbreite normiert, Y auf die echte Seitenhöhe.
        CGRect(x: max(0.005, min(0.96, rect.origin.x / refWidth)),
               y: max(0.005, min(0.96, rect.origin.y / max(1, pageHeightRef))),
               width: max(0.03, min(0.94, rect.width / refWidth)),
               height: max(0.02, min(0.94, rect.height / max(1, pageHeightRef))))
    }
}
