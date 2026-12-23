import UIKit
#if canImport(Vision)
import Vision
#endif

/// V237 (#3): EXPERIMENT „In Handschrift umwandeln" über Durchschnitts-Glyphen — KOMPLETT NEUE Pipeline.
///
/// V236 vertraute auf Vision-Zeichenboxen auf vollen Seiten (Segmentierung UND
/// Erkennung in einem Schritt) — Erkennungsfehler dort vergifteten Zuordnung
/// und Mittelung zu „Müll". V237 kehrt die Reihenfolge um:
/// 1. Segmentierung AUS DEN STROKES: Glyphen-Cluster per Geometrie (Union-Find
///    über Stift-Nachbarschaften in mm, i-Punkte/Umlaute angehängt). Das ist
///    deterministisch und ohne Vision korrekt.
/// 2. Erkennung PRO GLYPHE: jeder Cluster wird allein gerendert (groß,
///    gleichmäßige Strichstärke) und einzeln per Vision erkannt — isolierte
///    Zeichen erkennt Vision um Klassen zuverlässiger als Seiten-Kontext.
///    Nur exakt-ein-Zeichen-Treffer aus dem erlaubten Zeichensatz zählen.
/// 3. Mittelung wie gehabt (Mehrheitsform, normiert, resampelt), plus
///    Ausreißer-Verwerfung. Zusätzlich wird die Baseline-Relation pro Glyphe
///    gespeichert (Ober-/Unterlänge, x-Höhe).
/// 4. Setzen mit EINHEITLICHEM Maßstab (mittlere Glyphenhöhe = Ziel-Em) —
///    relative Größen bleiben erhalten statt alles in eine Box zu quetschen.
///
/// Das alte Glyphen-Bibliothek-System (`HandwritingFontStore`, eigene
/// Handschrift-Tabs) bleibt ungenutzt liegen (dormant parkiert).
enum HandwritingAverageExperiment {

    /// Eine gemittelte Glyphe: Strokes als resampelte Punktfolgen im
    /// Einheitskasten [0,1]×[0,1] (x nach rechts, y nach unten).
    struct Glyph {
        var strokes: [[CGPoint]]
        var widthMM: CGFloat
        var heightMM: CGFloat
        var strokeWidthMM: CGFloat
        var colorHex: String
        /// (Baselinie − Boxoberkante) / Boxhöhe der Vorlage — 1.0 = kein
        /// Unterlängen-Überstand, <1 = Unterlänge (g, y …), >1 = nur Oberkörper.
        var baselineRatio: CGFloat
    }

    struct Result {
        var templates: [Character: Glyph]
        var glyphCount: Int
        var pageCount: Int
    }

    /// Eine segmentierte Glyphe einer Seite (Strokes + Geometrie in mm UND
    /// seiten-normiert + Baseline-Relation ihrer Zeile).
    private struct Cluster {
        var strokes: [InkStroke]
        var bboxMM: CGRect
        var bboxNorm: CGRect
        var baselineRatio: CGFloat
    }

    /// Eine erkannte Schreib-Instanz eines Zeichens (Vorlage fürs Mitteln).
    private struct Instance {
        var strokes: [InkStroke]
        var bboxMM: CGRect
        var bboxNorm: CGRect
        var strokeWidthMM: CGFloat
        var colorHex: String
        var baselineRatio: CGFloat
    }

    private static let resampleCount = 24
    private static let maxPages = 40
    private static let maxInstancesPerChar = 30
    private static let maxTotalInstances = 3500

    // MARK: - Template-Aufbau aus allen Seiten

    /// Baut Durchschnitts-Glyphen aus den übergebenen Seiten. Rendering +
    /// Vision sind CPU-Arbeit — aus dem Aufrufer im Hintergrund aufrufen.
    static func buildTemplates(pages: [NotebookPage]) -> Result? {
        var instances: [Character: [Instance]] = [:]
        var totalInstances = 0
        var usedPages = 0
        var processedPages = 0

        for pg in pages {
            if processedPages >= maxPages || totalInstances >= maxTotalInstances { break }
            let strokes = pg.strokes.filter(isHandwritingStroke)
            guard strokes.count >= 3 else { continue }
            processedPages += 1
            let pageW = CGFloat(pg.widthMillimeters)
            let pageH = CGFloat(pg.heightMillimeters)
            guard pageW > 0, pageH > 0 else { continue }

            let clusters = glyphClusters(strokes: strokes, pageWidthMM: pageW,
                                         pageHeightMM: pageH)
            guard !clusters.isEmpty else { continue }
            usedPages += 1

            for cluster in clusters {
                guard let (char, _) = recognizeGlyph(cluster: cluster) else { continue }
                guard (instances[char]?.count ?? 0) < maxInstancesPerChar else { continue }
                let avgStrokeW = cluster.strokes.reduce(CGFloat(0)) {
                    $0 + CGFloat($1.appearance.widthMM)
                } / CGFloat(max(1, cluster.strokes.count))
                var colorCounts: [String: Int] = [:]
                for stroke in cluster.strokes {
                    colorCounts[stroke.appearance.color, default: 0] += 1
                }
                instances[char, default: []].append(Instance(
                    strokes: cluster.strokes,
                    bboxMM: cluster.bboxMM,
                    bboxNorm: cluster.bboxNorm,
                    strokeWidthMM: avgStrokeW,
                    colorHex: colorCounts.max(by: { $0.value < $1.value })?.key ?? "1D1B1C",
                    baselineRatio: cluster.baselineRatio))
                totalInstances += 1
            }

            // Frühstopp: sobald genügend Zeichen mit genügend Beispielen da sind.
            let readyCharacters = instances.values.filter { $0.count >= 3 }.count
            if readyCharacters >= 40 { break }
        }

        var templates: [Character: Glyph] = [:]
        var glyphTotal = 0
        for (char, list) in instances {
            if let glyph = averagedGlyph(from: list) {
                templates[char] = glyph
                glyphTotal += list.count
            }
        }
        guard !templates.isEmpty else { return nil }
        return Result(templates: templates, glyphCount: glyphTotal, pageCount: usedPages)
    }

    // MARK: - Segmentierung (Stroke-Geometrie, ohne Vision)

    /// Gruppiert die Strokes einer Seite in Glyphen-Cluster (mm-Raum):
    /// Union-Find über benachbarte Strokes (y-Überlappung + kleiner x-Abstand),
    /// dann i-Punkte/Umlaut-Striche an ihre Glyphe anhängen, dann Zeilen +
    /// Baseline je Zeile bestimmen.
    private static func glyphClusters(strokes: [InkStroke], pageWidthMM: CGFloat,
                                      pageHeightMM: CGFloat) -> [Cluster] {
        struct Item {
            var stroke: InkStroke
            var boxMM: CGRect
            var boxNorm: CGRect
        }
        let items: [Item] = strokes.map { st in
            let b = sampleBounds(st)
            return Item(stroke: st,
                        boxMM: CGRect(x: b.minX * pageWidthMM, y: b.minY * pageHeightMM,
                                      width: b.width * pageWidthMM, height: b.height * pageHeightMM),
                        boxNorm: b)
        }
        guard !items.isEmpty else { return [] }

        // Union-Find auf x-sortierter Reihenfolge (Nachbarschaftsfenster klein).
        let order = items.indices.sorted { items[$0].boxMM.minX < items[$1].boxMM.minX }
        var parent = Array(0..<items.count)
        func find(_ i: Int) -> Int {
            var root = i
            while parent[root] != root { root = parent[root] }
            var cur = i
            while parent[cur] != root {
                let next = parent[cur]
                parent[cur] = root
                cur = next
            }
            return root
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[rb] = ra }
        }
        for ii in order.indices {
            let i = order[ii]
            let a = items[i].boxMM
            var jj = ii + 1
            while jj < order.count {
                let j = order[jj]
                jj += 1
                let b = items[j].boxMM
                let xGap = b.minX - a.maxX
                if xGap > 7 { break }
                guard xGap < 1.6 + 0.35 * min(a.height, b.height) else { continue }
                let yOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                guard yOverlap > 0,
                      yOverlap >= 0.30 * min(a.height, b.height) else { continue }
                union(i, j)
            }
        }

        var groups: [Int: [Int]] = [:]
        for i in items.indices { groups[find(i), default: []].append(i) }
        var clusters: [Cluster] = groups.values.map { idxs in
            let boxMM = idxs.reduce(CGRect.null) { $0.union(items[$1].boxMM) }
            let boxNorm = idxs.reduce(CGRect.null) { $0.union(items[$1].boxNorm) }
            return Cluster(strokes: idxs.map { items[$0].stroke },
                           bboxMM: boxMM, bboxNorm: boxNorm, baselineRatio: 1)
        }
        guard !clusters.isEmpty else { return [] }

        let heights = clusters.map(\.bboxMM.height).sorted()
        let medianH = heights[heights.count / 2]
        guard medianH > 0.5 else { return clusters }

        // Kleine Cluster (Punkte von i/j, Umlaute) an die nächste große Glyphe
        // mit x-Überlappung anhängen (nächster Vertikalabstand gewinnt).
        var removed = Set<Int>()
        let hosts = clusters.indices.filter { clusters[$0].bboxMM.height >= 0.38 * medianH }
        for oi in clusters.indices where clusters[oi].bboxMM.height < 0.38 * medianH {
            let o = clusters[oi].bboxMM
            var best: Int? = nil
            var bestDist = CGFloat.greatestFiniteMagnitude
            for hi in hosts {
                let h = clusters[hi].bboxMM
                guard o.midX >= h.minX - 0.4 * h.width,
                      o.midX <= h.maxX + 0.4 * h.width else { continue }
                let dist = o.minY >= h.maxY ? o.minY - h.maxY
                    : (h.minY >= o.maxY ? h.minY - o.maxY : 0)
                if dist < bestDist {
                    bestDist = dist
                    best = hi
                }
            }
            if let best, bestDist < 1.3 * medianH {
                clusters[best].strokes.append(contentsOf: clusters[oi].strokes)
                clusters[best].bboxMM = clusters[best].bboxMM.union(o)
                clusters[best].bboxNorm = clusters[best].bboxNorm.union(clusters[oi].bboxNorm)
                removed.insert(oi)
            }
        }
        if !removed.isEmpty {
            clusters = clusters.enumerated()
                .filter { !removed.contains($0.offset) }
                .map(\.element)
        }

        // Zeilen über die Cluster-Mitten gruppieren; Baseline = Median der
        // Unterkanten je Zeile → baselineRatio pro Glyphe.
        let sorted = clusters.sorted { $0.bboxMM.midY < $1.bboxMM.midY }
        var result = sorted
        var lines: [[Int]] = []
        for (idx, cluster) in sorted.enumerated() {
            if let last = lines.last {
                let centerY = last.map { sorted[$0].bboxMM.midY }.reduce(0, +) / CGFloat(last.count)
                if abs(cluster.bboxMM.midY - centerY) < 0.55 * medianH {
                    lines[lines.count - 1].append(idx)
                    continue
                }
            }
            lines.append([idx])
        }
        for line in lines {
            let bottoms = line.map { sorted[$0].bboxMM.maxY }.sorted()
            guard let baseline = bottoms.last == nil ? nil : bottoms[bottoms.count / 2] else { continue }
            for idx in line {
                let b = result[idx].bboxMM
                if b.height > 0.01 {
                    result[idx].baselineRatio = min(1.6, max(0.25, (baseline - b.minY) / b.height))
                }
            }
        }
        return result
    }

    // MARK: - Erkennung pro Glyphe (isoliert)

    private static func recognizeGlyph(cluster: Cluster) -> (Character, Float)? {
        #if canImport(Vision)
        if let hit = recognizeGlyphOnce(cluster: cluster, widthMM: 4.2) { return hit }
        return recognizeGlyphOnce(cluster: cluster, widthMM: 7.5)
        #else
        return nil
        #endif
    }

    #if canImport(Vision)
    /// Rendert die Glyphe isoliert (Seitenverhältnis erhalten, groß, schwarze
    /// gleichmäßige Striche) und erkennt sie als EIN Zeichen. Nur Treffer
    /// mit genau einem erlaubten Zeichen zählen.
    private static func recognizeGlyphOnce(cluster: Cluster, widthMM: CGFloat)
        -> (Character, Float)? {
        let bboxNorm = cluster.bboxNorm
        guard bboxNorm.width > 0.0005, bboxNorm.height > 0.0005 else { return nil }
        let canvas: CGFloat = 240
        let aspect = cluster.bboxMM.width / max(0.01, cluster.bboxMM.height)
        let drawW = aspect >= 1 ? 196 : 196 * aspect
        let drawH = aspect >= 1 ? 196 / aspect : 196
        let offX = (canvas - drawW) / 2 / canvas
        let offY = (canvas - drawH) / 2 / canvas
        let scaleX = drawW / canvas
        let scaleY = drawH / canvas

        var unitStrokes: [InkStroke] = []
        unitStrokes.reserveCapacity(cluster.strokes.count)
        for st in cluster.strokes {
            var samples: [StrokeSample] = []
            samples.reserveCapacity(st.samples.count)
            for s in st.samples {
                let nx = (CGFloat(s.x) - bboxNorm.minX) / bboxNorm.width
                let ny = (CGFloat(s.y) - bboxNorm.minY) / bboxNorm.height
                samples.append(StrokeSample(
                    x: Double(offX + nx * scaleX),
                    y: Double(offY + ny * scaleY),
                    time: s.time, force: 0.55,
                    altitude: Double.pi / 2, azimuth: 0))
            }
            guard samples.count >= 2 else { continue }
            var appearance = InkAppearance()
            appearance.color = "000000"
            appearance.widthMM = widthMM
            unitStrokes.append(InkStroke(tool: .fineliner, samples: samples,
                                         appearance: appearance))
        }
        guard !unitStrokes.isEmpty,
              let image = PassivePageRenderer.render(
                strokes: unitStrokes, template: .defaultBlankA5,
                pixelSize: CGSize(width: canvas, height: canvas),
                includeTemplate: false),
              let cgImage = image.cgImage else { return nil }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        for observation in request.results ?? [] {
            for candidate in observation.topCandidates(3) {
                let text = candidate.string.trimmingCharacters(in: .whitespaces)
                guard text.count == 1, let ch = text.first,
                      isAllowedGlyphCharacter(ch) else { continue }
                return (ch, candidate.confidence)
            }
        }
        return nil
    }
    #endif

    private static let allowedGlyphCharacters: Set<Character> = Set(
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZäöüÄÖÜß0123456789.,;:!?()[]-'/\"&€$%+*=<>°")
    private static func isAllowedGlyphCharacter(_ ch: Character) -> Bool {
        allowedGlyphCharacters.contains(ch)
    }

    // MARK: - Mittelung

    /// Mittelt alle Instanzen eines Zeichens: Mehrheits-Strokeanzahl, Strokes
    /// pro Instanz sortiert (minX, dann minY), normiert + resampelt,
    /// punktweise gemittelt; danach Ausreißer (schlechtestes Viertel bei
    /// ≥8 Instanzen) verwerfen und neu mitteln.
    private static func averagedGlyph(from list: [Instance]) -> Glyph? {
        guard !list.isEmpty else { return nil }
        let poolAll = Array(list.prefix(maxInstancesPerChar))
        var counts: [Int: Int] = [:]
        for inst in poolAll { counts[inst.strokes.count, default: 0] += 1 }
        let modal = counts.max(by: { $0.value < $1.value })?.key ?? 1
        var pool = poolAll.filter { $0.strokes.count == modal }
        guard !pool.isEmpty else { return nil }

        func normalized(_ inst: Instance) -> [[CGPoint]] {
            let b = inst.bboxNorm
            return inst.strokes.sorted { a, c in
                let ba = sampleBounds(a), bc = sampleBounds(c)
                if abs(ba.minX - bc.minX) > 0.004 { return ba.minX < bc.minX }
                return ba.minY < bc.minY
            }.map { st in
                resampled(st.samples.map(\.point), count: resampleCount).map { pt in
                    CGPoint(x: b.width > 0 ? (pt.x - b.minX) / b.width : 0.5,
                            y: b.height > 0 ? (pt.y - b.minY) / b.height : 0.5)
                }
            }
        }
        func average(_ insts: [Instance]) -> [[CGPoint]]? {
            var acc: [[CGPoint]]? = nil
            var usedCount = 0
            for inst in insts {
                let pts = normalized(inst)
                if var a = acc {
                    guard a.count == pts.count else { continue }
                    for si in a.indices {
                        for pi in a[si].indices {
                            a[si][pi].x += pts[si][pi].x
                            a[si][pi].y += pts[si][pi].y
                        }
                    }
                    acc = a
                } else {
                    acc = pts
                }
                usedCount += 1
            }
            guard var a = acc, usedCount > 0 else { return nil }
            let n = CGFloat(usedCount)
            for si in a.indices {
                for pi in a[si].indices {
                    a[si][pi].x /= n
                    a[si][pi].y /= n
                }
            }
            return a
        }

        guard var finalStrokes = average(pool) else { return nil }

        // Ausreißer-Runde: Instanzen weit vom Mittel abwerfen, neu mitteln.
        if pool.count >= 8 {
            let deviations: [(index: Int, value: CGFloat)] = pool.enumerated().map { (i, inst) in
                let pts = normalized(inst)
                var sum: CGFloat = 0
                var cnt = 0
                for si in pts.indices where si < finalStrokes.count {
                    for pi in pts[si].indices where pi < finalStrokes[si].count {
                        sum += hypot(pts[si][pi].x - finalStrokes[si][pi].x,
                                     pts[si][pi].y - finalStrokes[si][pi].y)
                        cnt += 1
                    }
                }
                return (i, cnt > 0 ? sum / CGFloat(cnt) : 0)
            }
            let sortedDevs = deviations.map(\.value).sorted()
            let medianDev = sortedDevs[sortedDevs.count / 2]
            let kept = deviations
                .filter { $0.value <= max(0.02, medianDev * 1.7) }
                .map { pool[$0.index] }
            if kept.count >= max(2, pool.count / 2), kept.count < pool.count,
               let reaveraged = average(kept) {
                finalStrokes = reaveraged
                pool = kept
            }
        }

        func median(_ values: [CGFloat]) -> CGFloat {
            let sorted = values.sorted()
            return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        }
        var colorCounts: [String: Int] = [:]
        for inst in pool { colorCounts[inst.colorHex, default: 0] += 1 }
        return Glyph(
            strokes: finalStrokes,
            widthMM: median(pool.map { $0.bboxMM.width }),
            heightMM: median(pool.map { $0.bboxMM.height }),
            strokeWidthMM: median(pool.map(\.strokeWidthMM)),
            colorHex: colorCounts.max(by: { $0.value < $1.value })?.key ?? "1D1B1C",
            baselineRatio: median(pool.map(\.baselineRatio)))
    }

    // MARK: - Zieltext setzen

    /// Setzt `text` mit den Durchschnitts-Glyphen als echte Strokes.
    /// Layout in mm mit EINHEITLICHEM Maßstab (mittlere Glyphenhöhe bildet
    /// `emHeight × 0,85`): relative Größen/Wortabstände bleiben wie
    /// geschrieben; jede Glyphe sitzt auf der gemeinsamen Baseline
    /// (Unterlängen hängen durch, Oberlängen ragen auf). Fehlende Glyphen
    /// fallen auf die andere Schreibweise (klein/groß) zurück, sonst Abstand.
    static func makeStrokes(text: String, templates: [Character: Glyph],
                            origin: CGPoint, maxX: CGFloat, emHeight: CGFloat,
                            pageWidthMM: CGFloat, pageHeightMM: CGFloat) -> [InkStroke] {
        guard pageWidthMM > 0, pageHeightMM > 0 else { return [] }
        let heights = templates.values.map(\.heightMM).filter { $0 > 0.3 }.sorted()
        let medianH = heights.isEmpty ? 4 : heights[heights.count / 2]
        let scale = (emHeight * pageHeightMM * 0.85) / medianH
        let lineAdvance = medianH * scale * 1.55
        let spaceAdvance = medianH * scale * 0.55
        let tracking = medianH * scale * 0.10
        let originXMM = origin.x * pageWidthMM
        let maxXMM = maxX * pageWidthMM
        var xMM = originXMM
        var baselineMM = origin.y * pageHeightMM + medianH * scale * 0.85
        var out: [InkStroke] = []
        var timeBase: TimeInterval = 0

        func glyphFor(_ ch: Character) -> Glyph? {
            if let g = templates[ch] { return g }
            if ch.isLowercase, let up = ch.uppercased().first, let g = templates[up] { return g }
            if ch.isUppercase, let low = ch.lowercased().first, let g = templates[low] { return g }
            return nil
        }

        for ch in text {
            if ch == "\n" {
                xMM = originXMM
                baselineMM += lineAdvance
                continue
            }
            if ch == " " || ch == "\t" {
                xMM += spaceAdvance
                continue
            }
            guard let glyph = glyphFor(ch), glyph.heightMM > 0, glyph.widthMM > 0 else {
                xMM += medianH * scale * 0.42
                continue
            }
            let glyphWMM = glyph.widthMM * scale
            let glyphHMM = glyph.heightMM * scale
            if xMM + glyphWMM > maxXMM, xMM > originXMM + 0.01 {
                xMM = originXMM
                baselineMM += lineAdvance
            }
            let topMM = baselineMM - glyph.baselineRatio * glyphHMM
            var appearance = InkAppearance()
            appearance.color = glyph.colorHex
            appearance.widthMM = min(3, max(0.12, glyph.strokeWidthMM * scale))

            for strokePts in glyph.strokes {
                guard strokePts.count >= 2 else { continue }
                var samples: [StrokeSample] = []
                samples.reserveCapacity(strokePts.count)
                for (i, pt) in strokePts.enumerated() {
                    samples.append(StrokeSample(
                        x: Double((xMM + pt.x * glyphWMM) / pageWidthMM),
                        y: Double((topMM + pt.y * glyphHMM) / pageHeightMM),
                        time: timeBase + Double(i) * 0.016,
                        force: 0.55,
                        altitude: Double.pi / 2,
                        azimuth: 0))
                }
                if samples.count >= 2 {
                    out.append(InkStroke(tool: .fineliner, samples: samples,
                                         appearance: appearance))
                }
                timeBase += Double(strokePts.count) * 0.016 + 0.05
            }
            xMM += glyphWMM + tracking
        }
        return out
    }

    // MARK: - Texterkennung für die Freihand-Auswahl (Zieltext)

    /// Erkennt den Text eines Bildes (für die Freihand-Auswahl als Ziel).
    static func recognizeText(in image: UIImage) -> String? {
        guard let cgImage = image.cgImage else { return nil }
        #if canImport(Vision)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let joined = lines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
        #else
        return nil
        #endif
    }

    // MARK: - Geometrie-Helfer

    private static func isHandwritingStroke(_ stroke: InkStroke) -> Bool {
        !stroke.isText && !stroke.isImage && !stroke.isTable && !stroke.isNote
            && stroke.shape == nil
            && stroke.samples.count >= 2
            && (stroke.tool == .fineliner || stroke.tool == .pencil)
    }

    private static func sampleBounds(_ stroke: InkStroke) -> CGRect {
        guard let first = stroke.samples.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for s in stroke.samples {
            minX = min(minX, s.x); maxX = max(maxX, s.x)
            minY = min(minY, s.y); maxY = max(maxY, s.y)
        }
        return CGRect(x: CGFloat(minX), y: CGFloat(minY),
                      width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
    }

    /// Arc-Length-Resampling auf exakt `count` Punkte (Endpunkte enthalten).
    private static func resampled(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard count > 0 else { return [] }
        guard let first = points.first else { return [] }
        guard points.count > 1 else { return Array(repeating: first, count: count) }

        var cumulative: [CGFloat] = [0]
        var total: CGFloat = 0
        for i in 1..<points.count {
            total += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
            cumulative.append(total)
        }
        guard total > 0.000001 else { return Array(repeating: first, count: count) }

        var out: [CGPoint] = []
        out.reserveCapacity(count)
        var segment = 1
        for i in 0..<count {
            let target = total * CGFloat(i) / CGFloat(count - 1)
            while segment < cumulative.count - 1 && cumulative[segment] < target {
                segment += 1
            }
            let segStart = cumulative[segment - 1]
            let segLen = max(0.000001, cumulative[segment] - segStart)
            let t = min(1, max(0, (target - segStart) / segLen))
            let a = points[segment - 1]
            let b = points[segment]
            out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
        return out
    }
}
