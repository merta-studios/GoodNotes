import Foundation
import UIKit
import Vision

/// OCR geometry is stored in page-normalized, top-left coordinates so search results
/// remain independent of the page's thumbnail size and can be rendered on any device.
struct PageOCRNormalizedRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(_ rect: CGRect) {
        x = Double(rect.minX)
        y = Double(rect.minY)
        width = Double(rect.width)
        height = Double(rect.height)
    }

    var cgRect: CGRect {
        CGRect(x: CGFloat(x), y: CGFloat(y),
               width: CGFloat(width), height: CGFloat(height))
    }
}

struct PageOCRLine: Codable {
    let text: String
    let bounds: PageOCRNormalizedRect
    let confidence: Float
}

/// A single page's complete on-device Vision output. Text and line boxes are saved
/// per document/page; the page image is a small separate JPEG used by the result UI.
struct PageOCRStoredPage: Codable {
    static let currentFormatVersion = 1

    let formatVersion: Int
    let pageID: UUID
    let pageAspect: Double
    let lines: [PageOCRLine]
}

struct PageOCRSearchMatch {
    let id: String
    let pageID: UUID
    let pageIndex: Int
    let lineIndex: Int
    let pageAspect: CGFloat
    let snippet: String
    let snippetHighlightRange: NSRange
    let pageBounds: CGRect
    let highlightBounds: CGRect
    let thumbnailData: Data?
}

struct PageOCRSearchSnapshot {
    let matches: [PageOCRSearchMatch]
    let pendingPageIDs: [UUID]
}

/// Per-document OCR index. Each page is an independent small file, so a notebook
/// with hundreds of pages is never decoded or rewritten as one large index. Disk
/// work is serialized off the main thread and all writes are generation-checked:
/// an OCR result captured before a page edit can never replace the newly-pending state.
final class PageOCRIndexStore {
    static let shared = PageOCRIndexStore()

    private struct PageKey: Hashable {
        let documentID: UUID
        let pageID: UUID
    }

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "de.mertastudios.goodnotes.page-ocr-index",
                                        qos: .utility)
    private var generations: [PageKey: UInt64] = [:]
    /// Permanently purged document IDs are tombstoned for this process so an OCR
    /// result already rendering in the background cannot recreate deleted sidecars.
    private var deletedDocumentIDs: Set<UUID> = []
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private init() {}

    func generation(documentID: UUID, pageID: UUID) -> UInt64 {
        let key = PageKey(documentID: documentID, pageID: pageID)
        lock.lock()
        defer { lock.unlock() }
        guard !deletedDocumentIDs.contains(documentID) else { return UInt64.max }
        if generations[key] == nil { generations[key] = 0 }
        return generations[key] ?? 0
    }

    /// Permanently removes one document's OCR folder and rejects any result that
    /// was still rendering when the document was purged from the library.
    func deleteDocument(documentID: UUID) {
        lock.lock()
        deletedDocumentIDs.insert(documentID)
        let documentKeys = generations.keys.filter { $0.documentID == documentID }
        for key in documentKeys {
            generations.removeValue(forKey: key)
        }
        lock.unlock()
        ioQueue.async {
            try? FileManager.default.removeItem(at: self.documentFolderURL(documentID: documentID))
        }
    }

    /// Invalidating only removes this page's recognized text/boxes. Other pages in
    /// the same document retain their index and remain searchable.
    func invalidate(documentID: UUID, pageID: UUID) {
        let key = PageKey(documentID: documentID, pageID: pageID)
        lock.lock()
        guard !deletedDocumentIDs.contains(documentID) else {
            lock.unlock()
            return
        }
        generations[key, default: 0] &+= 1
        lock.unlock()
        ioQueue.async {
            try? FileManager.default.removeItem(at: self.resultURL(documentID: documentID, pageID: pageID))
            try? FileManager.default.removeItem(at: self.thumbnailURL(documentID: documentID, pageID: pageID))
        }
    }

    func save(_ page: PageOCRStoredPage,
              thumbnailData: Data?,
              documentID: UUID,
              expectedGeneration: UInt64,
              completion: ((Bool) -> Void)? = nil) {
        ioQueue.async {
            let key = PageKey(documentID: documentID, pageID: page.pageID)
            guard let currentGeneration = self.currentGeneration(for: key),
                  currentGeneration == expectedGeneration,
                  let encoded = try? self.encoder.encode(page) else {
                DispatchQueue.main.async { completion?(false) }
                return
            }
            do {
                try FileManager.default.createDirectory(
                    at: self.documentFolderURL(documentID: documentID),
                    withIntermediateDirectories: true)
                try encoded.write(to: self.resultURL(documentID: documentID, pageID: page.pageID),
                                  options: .atomic)
                if let thumbnailData {
                    try thumbnailData.write(
                        to: self.thumbnailURL(documentID: documentID, pageID: page.pageID),
                        options: .atomic)
                } else {
                    try? FileManager.default.removeItem(
                        at: self.thumbnailURL(documentID: documentID, pageID: page.pageID))
                }
                // If an edit raced the write, its invalidation is queued after this
                // serialized write and removes the stale result before another search.
                let stillCurrent = self.currentGeneration(for: key).map {
                    $0 == expectedGeneration
                } ?? false
                DispatchQueue.main.async { completion?(stillCurrent) }
            } catch {
                DispatchQueue.main.async { completion?(false) }
            }
        }
    }

    func pendingPageIDs(documentID: UUID,
                        pageIDs: [UUID],
                        completion: @escaping ([UUID]) -> Void) {
        ioQueue.async {
            guard !self.isDocumentDeleted(documentID) else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let pending = pageIDs.filter { pageID in
                guard let stored = self.readPage(documentID: documentID, pageID: pageID) else { return true }
                return stored.formatVersion != PageOCRStoredPage.currentFormatVersion || stored.pageID != pageID
            }
            DispatchQueue.main.async { completion(pending) }
        }
    }

    func search(documentID: UUID,
                pageIDs: [UUID],
                query: String,
                completion: @escaping (PageOCRSearchSnapshot) -> Void) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        ioQueue.async {
            var matches: [PageOCRSearchMatch] = []
            var pending: [UUID] = []
            guard !needle.isEmpty, !self.isDocumentDeleted(documentID) else {
                DispatchQueue.main.async {
                    completion(PageOCRSearchSnapshot(matches: [], pendingPageIDs: []))
                }
                return
            }

            for (pageIndex, pageID) in pageIDs.enumerated() {
                autoreleasepool {
                    guard let stored = self.readPage(documentID: documentID, pageID: pageID) else {
                        pending.append(pageID)
                        return
                    }
                    guard stored.formatVersion == PageOCRStoredPage.currentFormatVersion,
                          stored.pageID == pageID else {
                        pending.append(pageID)
                        return
                    }

                    let thumb = try? Data(contentsOf: self.thumbnailURL(documentID: documentID,
                                                                        pageID: pageID))
                    for (lineIndex, line) in stored.lines.enumerated() {
                        let source = line.text as NSString
                        var scan = NSRange(location: 0, length: source.length)
                        while scan.length > 0 {
                            let found = source.range(of: needle, options: [.caseInsensitive], range: scan)
                            guard found.location != NSNotFound, found.length > 0 else { break }
                            let snippet = Self.contextSnippet(in: source, matching: found, context: 34)
                            let lineRect = line.bounds.cgRect
                            let totalLength = max(1, source.length)
                            let x0 = CGFloat(found.location) / CGFloat(totalLength)
                            let x1 = CGFloat(NSMaxRange(found)) / CGFloat(totalLength)
                            // Vision stores a line-level box. The proportional sub-box
                            // gives the preview a clear green word marker without storing
                            // a second, query-specific Vision result.
                            let wordRect = CGRect(
                                x: lineRect.minX + lineRect.width * x0,
                                y: lineRect.minY,
                                width: max(0.015, lineRect.width * (x1 - x0)),
                                height: lineRect.height)
                            let matchID = "\(pageID.uuidString)-\(lineIndex)-\(found.location)-\(found.length)"
                            matches.append(PageOCRSearchMatch(
                                id: matchID,
                                pageID: pageID,
                                pageIndex: pageIndex,
                                lineIndex: lineIndex,
                                pageAspect: CGFloat(stored.pageAspect),
                                snippet: snippet.text,
                                snippetHighlightRange: snippet.highlightRange,
                                pageBounds: lineRect,
                                highlightBounds: wordRect,
                                thumbnailData: thumb))
                            let nextLocation = NSMaxRange(found)
                            guard nextLocation < source.length else { break }
                            scan = NSRange(location: nextLocation, length: source.length - nextLocation)
                        }
                    }
                }
            }
            DispatchQueue.main.async {
                completion(PageOCRSearchSnapshot(matches: matches, pendingPageIDs: pending))
            }
        }
    }

    func pruneDeletedPages(documentID: UUID, retaining pageIDs: Set<UUID>) {
        ioQueue.async {
            guard !self.isDocumentDeleted(documentID) else { return }
            // Invalidate any recognition already in flight for a removed page before
            // it can enqueue a later save on this same serial queue.
            self.lock.lock()
            let obsoleteKeys = self.generations.keys.filter {
                $0.documentID == documentID && !pageIDs.contains($0.pageID)
            }
            for key in obsoleteKeys {
                self.generations[key, default: 0] &+= 1
            }
            self.lock.unlock()

            let folder = self.documentFolderURL(documentID: documentID)
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil) else { return }
            let retainedNames = Set(pageIDs.map { $0.uuidString })
            for file in files where file.pathExtension == "json" || file.pathExtension == "jpg" {
                let name = file.deletingPathExtension().lastPathComponent
                guard UUID(uuidString: name) != nil, !retainedNames.contains(name) else { continue }
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func currentGeneration(for key: PageKey) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        guard !deletedDocumentIDs.contains(key.documentID) else { return nil }
        return generations[key] ?? 0
    }

    private func isDocumentDeleted(_ documentID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return deletedDocumentIDs.contains(documentID)
    }

    private func readPage(documentID: UUID, pageID: UUID) -> PageOCRStoredPage? {
        guard let data = try? Data(contentsOf: resultURL(documentID: documentID, pageID: pageID)) else {
            return nil
        }
        return try? decoder.decode(PageOCRStoredPage.self, from: data)
    }

    private func documentFolderURL(documentID: UUID) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("GoodNotes/PageOCR/\(documentID.uuidString)",
                                           isDirectory: true)
    }

    private func resultURL(documentID: UUID, pageID: UUID) -> URL {
        documentFolderURL(documentID: documentID)
            .appendingPathComponent("\(pageID.uuidString).json", isDirectory: false)
    }

    private func thumbnailURL(documentID: UUID, pageID: UUID) -> URL {
        documentFolderURL(documentID: documentID)
            .appendingPathComponent("\(pageID.uuidString).jpg", isDirectory: false)
    }

    private static func contextSnippet(in source: NSString,
                                      matching range: NSRange,
                                      context: Int) -> (text: String, highlightRange: NSRange) {
        let start = max(0, range.location - context)
        let end = min(source.length, NSMaxRange(range) + context)
        let prefix = start > 0 ? "…" : ""
        let suffix = end < source.length ? "…" : ""
        let content = source.substring(with: NSRange(location: start, length: end - start))
        let highlight = NSRange(location: prefix.utf16.count + range.location - start,
                                length: range.length)
        return (prefix + content + suffix, highlight)
    }
}

struct PageOCRRecognition {
    let page: PageOCRStoredPage
    let thumbnailData: Data?
}

/// Memory-bounded, serial on-device Vision OCR. `PassivePageRenderer` rasterizes
/// the complete page (ink, typed text, inserted images, templates and imported PDF
/// backgrounds), then Vision handles the resulting bitmap off the UI thread.
enum PageOCRRecognizer {
    private static let queue = DispatchQueue(label: "de.mertastudios.goodnotes.vision-ocr",
                                             qos: .utility)

    static var isAvailable: Bool {
        !VNRecognizeTextRequest.supportedRevisions.isEmpty
    }

    static func recognize(page: NotebookPage,
                          completion: @escaping (PageOCRRecognition?) -> Void) {
        queue.async {
            guard isAvailable else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let aspect = max(0.2, min(5, CGFloat(page.template.aspectRatio)))
            let longEdge: CGFloat = 1440
            let pixelSize = aspect >= 1
                ? CGSize(width: longEdge / aspect, height: longEdge)
                : CGSize(width: longEdge, height: longEdge * aspect)

            let recognition: PageOCRRecognition? = autoreleasepool {
                guard let image = PassivePageRenderer.render(
                    strokes: page.strokes,
                    template: page.template,
                    pixelSize: pixelSize,
                    includeTemplate: true),
                      let cgImage = image.cgImage else { return nil }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                if #available(iOS 16.0, *) {
                    request.automaticallyDetectsLanguage = true
                }
                do {
                    try VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
                        .perform([request])
                } catch {
                    return nil
                }
                let lines = (request.results ?? []).compactMap { observation -> (PageOCRLine, CGFloat, CGFloat)? in
                    guard let text = observation.topCandidates(1).first?.string,
                          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                    let box = observation.boundingBox
                    // Vision coordinates start at the lower-left; persist top-left page space.
                    let normalized = CGRect(x: box.minX,
                                            y: 1 - box.maxY,
                                            width: box.width,
                                            height: box.height)
                    let confidence = observation.topCandidates(1).first?.confidence ?? 0
                    return (PageOCRLine(text: text,
                                        bounds: PageOCRNormalizedRect(normalized),
                                        confidence: confidence), normalized.minY, normalized.minX)
                }.sorted { lhs, rhs in
                    if abs(lhs.1 - rhs.1) > 0.002 { return lhs.1 < rhs.1 }
                    return lhs.2 < rhs.2
                }.map(\.0)

                let stored = PageOCRStoredPage(
                    formatVersion: PageOCRStoredPage.currentFormatVersion,
                    pageID: page.id,
                    pageAspect: Double(aspect),
                    lines: lines)
                return PageOCRRecognition(page: stored,
                                          thumbnailData: makeThumbnail(from: image,
                                                                       pageAspect: aspect))
            }
            DispatchQueue.main.async { completion(recognition) }
        }
    }

    private static func makeThumbnail(from image: UIImage, pageAspect: CGFloat) -> Data? {
        let side: CGFloat = 256
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            UIColor(white: 0.94, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let inset: CGFloat = 14
            let available = CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
            let fitted: CGRect
            if pageAspect >= 1 {
                let h = available.height
                let w = h / pageAspect
                fitted = CGRect(x: available.midX - w * 0.5, y: available.minY, width: w, height: h)
            } else {
                let w = available.width
                let h = w * pageAspect
                fitted = CGRect(x: available.minX, y: available.midY - h * 0.5, width: w, height: h)
            }
            image.draw(in: fitted)
        }
        return thumb.jpegData(compressionQuality: 0.72)
    }
}
