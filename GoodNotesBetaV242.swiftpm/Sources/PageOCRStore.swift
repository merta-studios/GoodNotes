import Foundation
import UIKit
#if canImport(Vision)
import Vision
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

// V227 (#4): Echte Dokument-Suche per Apple Vision (OCR über die GERENDERTE Seite —
// Handschrift, Textfelder, Bilder und importierte Seitenhintergründe gleichermaßen).
//
// System-Regeln (Auftrag):
//  * Jede Seite merkt sich ihren Fingerabdruck (SHA-256 über die kodierte Seite).
//    Ändert sich eine Seite (zeichnen/verschieben/löschen/…), passt der Fingerabdruck
//    nicht mehr → der erkannte Text wird verworfen und die Seite neu erkannt.
//  * Beim Fokussieren einer Seite werden ALLE noch nicht erkannten Seiten des
//    Dokuments in den Hintergrund eingereiht (fokussierte Seite zuerst, dann die
//    Nachbarn nach außen, Rest aufsteigend) — seriell, eine Seite nach dem anderen,
//    damit auch 20 volle Dokumente beim Update weder crashen noch die App lahmlegen.
//  * Erkannter Text + Bounding Boxes werden pro Seite im Dokumentordner
//    (`ocr/<pageID>.json`) persistiert — die Suche liest nur noch diesen Speicher.
//  * Ist Vision auf dem Gerät nicht verfügbar, meldet `isAvailable == false`
//    (die Such-Seitenleiste zeigt dann den Hinweistext).

/// Eine erkannte Textzeile inkl. normierter Vision-BoundingBox
/// (0...1, Ursprung unten links, wie VNRecognizedTextObservation).
struct OCRTextLine: Codable {
    var text: String
    var bounds: CGRect
}

/// Persistierter Erkennungsstand einer Seite.
struct PageOCRRecord: Codable {
    var pageID: UUID
    var fingerprint: String
    var lines: [OCRTextLine]
    var recognizedAt: Date
}

final class PageOCRStore: @unchecked Sendable {
    static let shared = PageOCRStore()

    // MARK: - Verfügbarkeit

    private static var cachedAvailability: Bool?
    private static let availabilityLock = NSLock()

    /// True, wenn Apple Vision Texterkennung (deutsch/englisch) auf diesem Gerät läuft.
    static var isAvailable: Bool {
        availabilityLock.lock()
        defer { availabilityLock.unlock() }
        if let cachedAvailability { return cachedAvailability }
        var available = false
        #if canImport(Vision)
        if #available(iOS 13.0, *) {
            let request = VNRecognizeTextRequest()
            if let languages = try? request.supportedRecognitionLanguages() {
                available = languages.contains("de-DE") || languages.contains("en-US")
            }
        }
        #endif
        cachedAvailability = available
        return available
    }

    // MARK: - Jobs & Fortschritt

    private struct Job {
        let documentID: UUID
        let page: NotebookPage
        let revision: UInt64
        let generation: Int
    }

    /// Fortschritt pro Dokument: (pending+laufende Seiten, läuft gerade).
    /// Wird immer auf dem Main-Thread gemeldet.
    var onProgress: ((UUID, Int, Bool) -> Void)?

    private let lock = NSLock()
    private var records: [UUID: PageOCRRecord] = [:]
    private var generations: [UUID: Int] = [:]
    private var fingerprintCache: [UUID: (revision: UInt64, fingerprint: String)] = [:]
    private var queuedByPage: [UUID: Job] = [:]
    /// Einreihungs-Reihenfolge (fokussierte Seite zuerst, dann Nachbarn nach außen).
    private var queueOrder: [UUID] = []
    private var runningPageID: UUID?
    private var pendingByDocument: [UUID: Int] = [:]

    private let queue = DispatchQueue(label: "de.mertastudios.goodnotes.pageOCR", qos: .utility)

    private init() {}

    // MARK: - Fingerabdruck

    /// SHA-256 über die kodierte Seite (Striche, Geometrie, Bilder, Text, Vorlage).
    /// Wird nur bei geänderter Revision neu berechnet (pro Sitzung gecacht) — jede
    /// inhaltliche Änderung einer Seite erzeugt einen neuen Fingerabdruck und damit
    /// einen neuen Erkennungsdurchlauf, ganz ohne Änderung der Seiten-ID.
    func fingerprint(for page: NotebookPage, revision: UInt64) -> String {
        lock.lock()
        if let hit = fingerprintCache[page.id], hit.revision == revision {
            lock.unlock()
            return hit.fingerprint
        }
        lock.unlock()
        let fp = Self.makeFingerprint(for: page)
        lock.lock()
        fingerprintCache[page.id] = (revision, fp)
        lock.unlock()
        return fp
    }

    private static func makeFingerprint(for page: NotebookPage) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        guard let data = try? encoder.encode(page) else { return "unencodable-\(page.id)" }
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        return "\(data.count)-\(page.strokes.count)"
        #endif
    }

    // MARK: - Speicherzugriff

    /// Erkannter Text einer Seite (RAM-Cache, sonst lazy von der Platte).
    /// Liefert nur dann ein Ergebnis, wenn der Fingerabdruck noch zur Seite passt —
    /// NotebookView übergibt die aktuelle Revision; ohne Revision (reine Lese-Sicht
    /// der Suche) wird der gespeicherte Stand geliefert und per Fingerabdruck-Vergleich
    /// in `enqueue` verworfen, sobald er nicht mehr passt.
    func record(documentID: UUID, pageID: UUID) -> PageOCRRecord? {
        lock.lock()
        if let hit = records[pageID] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        guard let loaded = Self.loadRecord(documentID: documentID, pageID: pageID) else { return nil }
        lock.lock()
        if records[pageID] == nil { records[pageID] = loaded }
        let result = records[pageID]
        lock.unlock()
        return result
    }

    /// Aktueller Fingerabdruck einer Seite (für den Stale-Vergleich der Suche).
    func isRecordCurrent(_ record: PageOCRRecord, for page: NotebookPage, revision: UInt64) -> Bool {
        record.fingerprint == fingerprint(for: page, revision: revision)
    }

    /// Seite aus dem OCR-Speicher werfen (Erkannter Text weg, Datei weg, Generation
    /// hoch — laufende Erkennungen dieser Seite werden beim Fertigwerden verworfen).
    func invalidate(documentID: UUID, pageID: UUID) {
        lock.lock()
        generations[pageID, default: 0] += 1
        records.removeValue(forKey: pageID)
        fingerprintCache.removeValue(forKey: pageID)
        lock.unlock()
        let url = Self.recordURL(documentID: documentID, pageID: pageID)
        queue.async { try? FileManager.default.removeItem(at: url) }
    }

    func generation(for pageID: UUID) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return generations[pageID, default: 0]
    }

    // MARK: - Einreihen

    /// Reiht alle noch nicht (oder nicht mehr aktuell) erkannten Seiten des Dokuments
    /// ein: fokussierte Seite zuerst, dann Nachbarn im Wechsel nach außen, Rest
    /// aufsteigend. Serielle Abarbeitung auf der Hintergrund-Queue — der Main-Thread
    /// bleibt frei, egal wie viele Seiten offen sind.
    func enqueue(documentID: UUID, pages: [NotebookPage], revisions: [UInt64],
                 prioritizeIndex: Int, unloadedPageIDs: Set<UUID>) {
        guard Self.isAvailable, !pages.isEmpty else { return }
        var orderedIndices: [Int] = []
        if pages.indices.contains(prioritizeIndex) { orderedIndices.append(prioritizeIndex) }
        var step = 1
        while orderedIndices.count < pages.count {
            let lo = prioritizeIndex - step
            let hi = prioritizeIndex + step
            if pages.indices.contains(lo) { orderedIndices.append(lo) }
            if orderedIndices.count < pages.count, pages.indices.contains(hi) { orderedIndices.append(hi) }
            step += 1
        }
        let snapshot = orderedIndices.map { idx in
            (page: pages[idx],
             revision: revisions.indices.contains(idx) ? revisions[idx] : 0,
             unloaded: unloadedPageIDs.contains(pages[idx].id))
        }
        queue.async { [weak self] in
            self?.enqueueSnapshots(documentID: documentID, snapshots: snapshot)
        }
    }

    private func enqueueSnapshots(documentID: UUID,
                                  snapshots: [(page: NotebookPage, revision: UInt64, unloaded: Bool)]) {
        var newJobs: [Job] = []
        for item in snapshots where !item.unloaded {
            let page = item.page
            // Leere Seite ohne importiertes Hintergrundbild: nichts zu erkennen,
            // aber als „erkannt (leer)" merken, damit sie nicht dauerhaft offen bleibt.
            if page.strokes.isEmpty && page.template.importedImageID == nil {
                let fp = fingerprint(for: page, revision: item.revision)
                saveRecord(PageOCRRecord(pageID: page.id, fingerprint: fp, lines: [],
                                         recognizedAt: Date()),
                           documentID: documentID)
                continue
            }
            lock.lock()
            let gen = generations[page.id, default: 0]
            let alreadyQueued = queuedByPage[page.id] != nil
            let isRunning = runningPageID == page.id
            lock.unlock()
            if alreadyQueued || isRunning { continue }
            if let existing = record(documentID: documentID, pageID: page.id) {
                if existing.fingerprint == fingerprint(for: page, revision: item.revision) {
                    continue // noch aktuell — nichts zu tun
                }
                // Fingerabdruck passt nicht mehr: alten Stand sofort aus dem
                // RAM-Cache werfen, damit die Suche keine stale Treffer zeigt.
                lock.lock()
                records.removeValue(forKey: page.id)
                lock.unlock()
            }
            newJobs.append(Job(documentID: documentID, page: page,
                               revision: item.revision, generation: gen))
        }
        guard !newJobs.isEmpty else {
            reportProgress(documentID: documentID)
            return
        }
        lock.lock()
        for job in newJobs where queuedByPage[job.page.id] == nil {
            queuedByPage[job.page.id] = job
            queueOrder.append(job.page.id)
            pendingByDocument[job.documentID, default: 0] += 1
        }
        let needsPump = runningPageID == nil && queuedByPage.values.contains { $0.documentID == documentID }
        lock.unlock()
        reportProgress(documentID: documentID)
        if needsPump {
            pump()
        }
    }

    /// Serielle Abarbeitung: immer die wichtigste offene Aufgabe (kleinste
    /// Einreihungs-Position = Reihenfolge der `queuedByPage`-Einfügung ist nicht
    /// garantiert; wir nehmen die Aufgabe der fokussierten Seite zuerst über die
    /// mitgespeicherte Reihenfolge — vereinfacht: älteste Einreihung zuerst).
    private func pump() {
        lock.lock()
        guard runningPageID == nil else {
            lock.unlock()
            return
        }
        var next: Job?
        while next == nil && !queueOrder.isEmpty {
            let candidateID = queueOrder.removeFirst()
            if let job = queuedByPage[candidateID] {
                queuedByPage.removeValue(forKey: candidateID)
                next = job
            }
        }
        guard let next else {
            lock.unlock()
            return
        }
        runningPageID = next.page.id
        lock.unlock()
        queue.async { [weak self] in
            self?.process(job: next)
        }
    }

    private func process(job: Job) {
        let page = job.page
        let fp = fingerprint(for: page, revision: job.revision)
        let lines = Self.recognize(page: page)
        // Nur speichern, wenn die Seite seit dem Einreihen NICHT geändert wurde.
        lock.lock()
        let stillCurrent = generations[page.id, default: 0] == job.generation
        lock.unlock()
        if stillCurrent, let lines {
            saveRecord(PageOCRRecord(pageID: page.id, fingerprint: fp, lines: lines,
                                     recognizedAt: Date()),
                       documentID: job.documentID)
        }
        lock.lock()
        runningPageID = nil
        pendingByDocument[job.documentID, default: 1] -= 1
        if pendingByDocument[job.documentID] == 0 { pendingByDocument.removeValue(forKey: job.documentID) }
        let hasMore = !queuedByPage.isEmpty
        lock.unlock()
        reportProgress(documentID: job.documentID)
        if hasMore { pump() }
    }

    func pendingCount(documentID: UUID) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return pendingByDocument[documentID, default: 0]
    }

    private func reportProgress(documentID: UUID) {
        lock.lock()
        let pending = pendingByDocument[documentID, default: 0]
        let running = runningPageID != nil
        let callback = onProgress
        lock.unlock()
        DispatchQueue.main.async {
            callback?(documentID, pending, running)
        }
    }

    // MARK: - Persistenz (Documents/<docID>/ocr/<pageID>.json)

    private static func recordURL(documentID: UUID, pageID: UUID) -> URL {
        DocumentLibraryStore.shared.ocrFolderURL(for: documentID)
            .appendingPathComponent("\(pageID.uuidString).json")
    }

    private func saveRecord(_ record: PageOCRRecord, documentID: UUID) {
        lock.lock()
        records[record.pageID] = record
        lock.unlock()
        let url = Self.recordURL(documentID: documentID, pageID: record.pageID)
        queue.async {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(record) {
                try? data.write(to: url, options: [.atomic])
            }
        }
    }

    private static func loadRecord(documentID: UUID, pageID: UUID) -> PageOCRRecord? {
        let url = recordURL(documentID: documentID, pageID: pageID)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PageOCRRecord.self, from: data) else {
            return nil
        }
        return decoded
    }

    // MARK: - Vision-Erkennung einer gerenderten Seite

    /// Rendert die Seite (Vorlage + alle Striche/Bilder/Texte) in ~1600 px Breite
    /// und lässt Apple Vision darüber laufen. Liefert Zeilen in Leserichtung
    /// (oben → unten, links → rechts) mit normierten Bounding Boxes.
    /// `nil` = Erkennung fehlgeschlagen (Seite bleibt offen für einen neuen Versuch).
    private static func recognize(page: NotebookPage) -> [OCRTextLine]? {
        #if canImport(Vision)
        guard #available(iOS 13.0, *) else { return nil }
        var pixelW: CGFloat = 1600
        let aspect = max(0.05, page.template.aspectRatio)
        // V230 (#2): Das Render-Bild MUSS das wahre Seitenverhältnis behalten —
        // die alte 2400er-Kappe stauchte hohe Seiten (Verhältnis > 1.5) vertikal,
        // wodurch die normierten Vision-Boxen gegen die echte Seite verrutschten
        // (Such-Markierungen lagen daneben). Bei Überschreitung wird die Breite
        // proportional reduziert statt die Höhe zu kappen.
        var pixelH = max(320, (1600 * aspect).rounded())
        if pixelH > 2800 {
            pixelH = 2800
            pixelW = (pixelH / aspect).rounded()
        }
        var cgImage: CGImage?
        autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.opaque = true
            format.scale = 1
            let image = UIGraphicsImageRenderer(
                size: CGSize(width: pixelW, height: pixelH), format: format
            ).image { renderer in
                PassivePageRenderer.drawVectorExportPage(
                    strokes: page.strokes,
                    template: page.template,
                    in: renderer.cgContext,
                    frame: CGRect(x: 0, y: 0, width: pixelW, height: pixelH),
                    includeTemplate: true,
                    opaqueBackgroundWhenNoTemplate: true,
                    crayonPixelSize: CGSize(width: pixelW, height: pixelH))
            }
            cgImage = image.cgImage
        }
        guard let cgImage else { return nil }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if let languages = try? request.supportedRecognitionLanguages() {
            var preferred: [String] = []
            for lang in ["de-DE", "en-US"] where languages.contains(lang) {
                preferred.append(lang)
            }
            if !preferred.isEmpty { request.recognitionLanguages = preferred }
        }
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let observations = request.results ?? []
        // Leserichtung: oben→unten (Vision-Y ist unten→oben), je Zeile links→rechts;
        // Beobachtungen derselben visuellen Zeile zu einer Zeile verschmelzen.
        let sorted = observations.sorted { a, b in
            let dy = a.boundingBox.midY - b.boundingBox.midY
            let lineTol = max(a.boundingBox.height, b.boundingBox.height) * 0.45
            if abs(dy) > lineTol { return a.boundingBox.midY > b.boundingBox.midY }
            return a.boundingBox.minX < b.boundingBox.minX
        }
        var lines: [OCRTextLine] = []
        var currentParts: [String] = []
        var currentBounds: CGRect = .null
        var lastMidY: CGFloat?
        var lastHeight: CGFloat = 0
        func flush() {
            guard !currentParts.isEmpty, !currentBounds.isNull else { return }
            let text = currentParts.joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                lines.append(OCRTextLine(text: text, bounds: currentBounds))
            }
            currentParts.removeAll()
            currentBounds = .null
        }
        for obs in sorted {
            guard let top = obs.topCandidates(1).first else { continue }
            let piece = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            if let prevY = lastMidY {
                let lineTol = max(lastHeight, obs.boundingBox.height) * 0.52
                if abs(obs.boundingBox.midY - prevY) <= lineTol {
                    currentParts.append(piece)
                    currentBounds = currentBounds.union(obs.boundingBox)
                    continue
                }
            }
            flush()
            currentParts = [piece]
            currentBounds = obs.boundingBox
            lastMidY = obs.boundingBox.midY
            lastHeight = obs.boundingBox.height
        }
        flush()
        return lines
        #else
        return nil
        #endif
    }
}
