import Foundation
import UniformTypeIdentifiers

/// V201 (#26): the app's own document type for exchanging **pages**.
///
/// `.goodnotesadvanced` is a plain ZIP container (the repo already has `ZipArchiveWriter`, so no
/// new dependency and no binary format to maintain):
///
/// ```
/// pages.json   – [NotebookPage] in the app's own model (strokes, templates, text boxes …)
/// meta.json    – { format, version, createdAt, pageCount, pageAspect }
/// ```
///
/// Only pages are exchanged — never a whole library. Import appends the contained pages to the
/// document that is currently open, which is exactly what a "page exchange file" should do.
enum GoodNotesAdvancedFile {
    static let fileExtension = "goodnotesadvanced"
    static let pngTypeIdentifier = "de.mertastudios.goodnotes.advanced-pages"

    /// UTType is declared statically so the picker/export can use it even when the Info.plist
    /// declaration is not read (e.g. inside Swift Playgrounds).
    static var contentType: UTType {
        UTType(filenameExtension: fileExtension) ??
            UTType(exportedAs: "de.mertastudios.goodnotes.advanced-pages",
                   conformingTo: .zip)
    }

    // MARK: - Writing

    static func writeArchive(pages: [NotebookPage],
                             title: String,
                             to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = []
        encoder.dateEncodingStrategy = .iso8601
        let pageData = try encoder.encode(pages)
        let meta: [String: Any] = [
            "format": "GoodNotesAdvanced",
            "version": 1,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "pageCount": pages.count,
            "title": title,
            "bundleID": "de.mertastudios.goodnotes.betav29"
        ]
        let metaData = try JSONSerialization.data(withJSONObject: meta, options: [])
        try ZipArchiveWriter.write(entries: [
            ZipArchiveWriter.Entry(name: "pages.json", data: pageData),
            ZipArchiveWriter.Entry(name: "meta.json", data: metaData)
        ], to: url)
    }

    // MARK: - Reading

    enum ImportError: Error {
        case notAnArchive
        case noPages
        case unreadable
    }

    /// Reads the pages out of a `.goodnotesadvanced` file. Reading is intentionally tolerant:
    /// unknown keys are ignored by `Codable`, and a missing `meta.json` does not abort the import.
    static func readPages(from url: URL) throws -> [NotebookPage] {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count > 22 else {
            throw ImportError.notAnArchive
        }
        guard let entries = ZipArchiveReader.entries(in: data) else {
            throw ImportError.notAnArchive
        }
        guard let pageBytes = entries["pages.json"] else { throw ImportError.noPages }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let pages = try? decoder.decode([NotebookPage].self, from: pageBytes), !pages.isEmpty {
            return pages
        }
        // Fallback: maybe the file holds a single page object (hand-made file).
        if let page = try? decoder.decode(NotebookPage.self, from: pageBytes) {
            return [page]
        }
        throw ImportError.unreadable
    }

    /// Cheap check used by the picker: is this really one of our page archives?
    static func isPageArchive(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == fileExtension else { return false }
        guard let data = try? Data(contentsOf: url) else { return false }
        guard let entries = ZipArchiveReader.entries(in: data) else { return false }
        return entries["pages.json"] != nil
    }
}

/// Minimal ZIP *reader* for stored (uncompressed) entries — the counterpart of
/// `ZipArchiveWriter`, which only ever writes "store" method archives.
enum ZipArchiveReader {
    /// Returns `name → bytes` for every stored entry. `nil` when the bytes are not a ZIP archive.
    static func entries(in data: Data) -> [String: Data]? {
        let bytes = [UInt8](data)
        guard bytes.count > 22 else { return nil }
        // End of central directory: find the last occurrence of 0x06054b50.
        var eocd = -1
        var i = bytes.count - 22
        while i >= 0 {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        func u16(_ at: Int) -> Int { Int(bytes[at]) | (Int(bytes[at + 1]) << 8) }
        func u32(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8) | (Int(bytes[at + 2]) << 16) | (Int(bytes[at + 3]) << 24)
        }
        let entryCount = u16(eocd + 10)
        let centralOffset = u32(eocd + 16)
        guard centralOffset >= 0, centralOffset < bytes.count else { return nil }

        var result: [String: Data] = [:]
        var cursor = centralOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= bytes.count else { break }
            guard bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02 else { break }
            let method = u16(cursor + 10)
            let compressedSize = u32(cursor + 20)
            let nameLength = u16(cursor + 28)
            let extraLength = u16(cursor + 30)
            let commentLength = u16(cursor + 32)
            let localOffset = u32(cursor + 42)
            let nameStart = cursor + 46
            guard nameStart + nameLength <= bytes.count else { break }
            let name = String(bytes: bytes[nameStart..<(nameStart + nameLength)], encoding: .utf8) ?? ""
            cursor = nameStart + nameLength + extraLength + commentLength
            guard !name.isEmpty, localOffset + 30 <= bytes.count else { continue }
            guard bytes[localOffset] == 0x50, bytes[localOffset + 1] == 0x4B,
                  bytes[localOffset + 2] == 0x03, bytes[localOffset + 3] == 0x04 else { continue }
            let localNameLength = u16(localOffset + 26)
            let localExtraLength = u16(localOffset + 28)
            let dataStart = localOffset + 30 + localNameLength + localExtraLength
            guard dataStart + compressedSize <= bytes.count else { continue }
            let payload = Data(bytes[dataStart..<(dataStart + compressedSize)])
            // Only "store" (method 0) is written by `ZipArchiveWriter`; compressed entries from
            // other tools are skipped instead of pulling in zlib for a format we fully control.
            if method == 0 {
                result[name] = payload
            }
        }
        return result.isEmpty ? nil : result
    }
}
