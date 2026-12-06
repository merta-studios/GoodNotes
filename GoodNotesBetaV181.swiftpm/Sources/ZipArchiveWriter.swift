import Foundation

/// Minimal ZIP archive writer (store method, no compression) with CRC-32.
/// PNGs are already compressed, so storing them is lossless and cheap.
enum ZipArchiveWriter {

    struct Entry {
        let name: String
        let data: Data
    }

    enum ZipError: Error {
        case tooManyEntries
        case archiveTooLarge
    }

    // MARK: CRC-32

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    // MARK: Archive building

    /// Writes a ZIP archive to `url`. `entries` hold the file names (without directories) and their bytes.
    static func write(entries: [Entry], to url: URL) throws {
        guard entries.count <= 0xFFFF else { throw ZipError.tooManyEntries }

        var out = Data()
        out.reserveCapacity(entries.reduce(0) { $0 + $1.data.count + 128 })
        var central = Data()

        var offset: UInt64 = 0
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let nameLen = UInt16(nameData.count)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            guard size < UInt32.max - 1 else { throw ZipError.archiveTooLarge }

            // Local file header (sig 0x04034b50)
            var local = Data()
            local.appendLE(UInt32(0x04034b50))
            local.appendLE(UInt16(20))   // version needed
            local.appendLE(UInt16(0x0800)) // flags: UTF-8 names
            local.appendLE(UInt16(0))    // method: store
            local.appendLE(UInt16(0))    // mod time
            local.appendLE(UInt16(0x21)) // mod date (1980-01-01)
            local.appendLE(crc)
            local.appendLE(size)         // compressed size
            local.appendLE(size)         // uncompressed size
            local.appendLE(nameLen)
            local.appendLE(UInt16(0))    // extra length
            out.append(local)
            out.append(nameData)
            out.append(entry.data)

            // Central directory record (sig 0x02014b50)
            var cen = Data()
            cen.appendLE(UInt32(0x02014b50))
            cen.appendLE(UInt16(20))     // version made by
            cen.appendLE(UInt16(20))     // version needed
            cen.appendLE(UInt16(0x0800)) // flags: UTF-8 names
            cen.appendLE(UInt16(0))      // method: store
            cen.appendLE(UInt16(0))      // mod time
            cen.appendLE(UInt16(0x21))   // mod date
            cen.appendLE(crc)
            cen.appendLE(size)
            cen.appendLE(size)
            cen.appendLE(nameLen)
            cen.appendLE(UInt16(0))      // extra length
            cen.appendLE(UInt16(0))      // comment length
            cen.appendLE(UInt16(0))      // disk number
            cen.appendLE(UInt16(0))      // internal attrs
            cen.appendLE(UInt32(0))      // external attrs
            cen.appendLE(UInt32(truncatingIfNeeded: offset))
            central.append(cen)
            central.append(nameData)

            offset += UInt64(local.count + nameData.count) + UInt64(entry.data.count)
        }

        let centralOffset = UInt32(truncatingIfNeeded: out.count)
        out.append(central)
        let centralSize = UInt32(central.count)

        // End of central directory (sig 0x06054b50)
        var eocd = Data()
        eocd.appendLE(UInt32(0x06054b50))
        eocd.appendLE(UInt16(0))      // disk number
        eocd.appendLE(UInt16(0))      // disk with central dir
        eocd.appendLE(UInt16(entries.count))
        eocd.appendLE(UInt16(entries.count))
        eocd.appendLE(centralSize)
        eocd.appendLE(centralOffset)
        eocd.appendLE(UInt16(0))      // comment length
        out.append(eocd)

        try out.write(to: url, options: .atomic)
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func appendLE(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 24))
    }
}
