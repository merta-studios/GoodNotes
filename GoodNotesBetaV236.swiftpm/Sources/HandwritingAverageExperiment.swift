import UIKit
#if canImport(Vision)
import Vision
#endif

/// V236 (#3): EXPERIMENT „In Handschrift umwandeln" über Durchschnitts-Glyphen.
///
/// Ablauf:
/// 1. Seiten aller Dokumente rendern (nur Freihand-Strokes, ohne Vorlage).
/// 2. Apple Vision (`VNRecognizeTextRequest`) erkennt Zeichen + Bounding
///    Boxes pro Zeichen (`VNRecognizedText.boundingBox(for:)`).
/// 3. Die echten Strokes werden pro Zeichen zugeordnet (Zentroid in der Box,
///    Best-Fit bei Überlappung), in den Einheitskasten normiert, nach
///    Arc-Length resampelt und über alle Instanzen gemittelt — die
///    Mehrheitsform (modale Stroke-Anzahl) gewinnt.
/// 4. Der Zieltext wird mit den Durchschnittsformen als echte `InkStroke`s
///    zurückgeschrieben (`makeStrokes`).
///
/// Bewusst experimentell (der User will testen, ob das prinzipiell trägt):
/// Kontextformen (a-Anfangs-/Endform), Ligaturen, Umlaut-Zweitstriche über
/// der Box und mehrstrichige Glyphen jenseits der Mehrheitsform sind nur so
/// gut, wie Erkennung + Zuordnung es hergeben. Das alte
/// Glyphen-Bibliothek-System (`HandwritingFontStore`, eigene Handschrift-
/// Tabs) bleibt ungenutzt liegen (dormant parkiert).
enum HandwritingAverageExperiment {

    /// Eine gemittelte Glyphe: Strokes als resampelte Punktfolgen im
    /// Einheitskasten [0,1]×[0,1] (x nach rechts, y nach unten).
    struct Glyph {
        /// Je Stroke eine resampelte Punktfolge.
        var strokes: [[CGPoint]]
        var widthMM: CGFloat
        var heightMM: CGFloat
        var strokeWidthMM: CGFloat
        var colorHex: String
    }

    struct Result {
        var templates: [Character: Glyph]
        var glyphCount: Int
        var pageCount: Int
    }

    private static let resampleCount = 20
    private static let maxPages = 80
    private static let maxInstancesPerChar = 40

    /// Eine konkrete Schreib-Instanz eines Zeichens aus einer Seite.
    private struct GlyphInstance {
        let strokes: [InkStroke]
        let bbox: CGRect
        let widthMM: CGFloat
        let heightMM: CGFloat
        let strokeWidthMM: CGFloat
        let colorHex: String
    }

    // MARK: - Template-Aufbau aus allen Seiten

    /// Baut Durchschnitts-Glyphen aus den übergebenen Seiten. Rein CPU-seitig
    /// (Rendering + Vision) — aus dem Aufrufer im Hintergrund aufrufen.
    static func buildTemplates(pages: [NotebookPage]) -> Result? {
        let candidates = Array(pages.filter { pg in
            pg.strokes.contains { isHandwritingStroke($0) }
        }.prefix(maxPages))
        guard !candidates.isEmpty else { return nil }

        var instances: [Character: [GlyphInstance]] = [:]
        var usedPages = 0

        for pg in candidates {
            let strokes = pg.strokes.filter(isHandwritingStroke)
            guard strokes.count >= 3 else { continue }
            let pageWidthMM = CGFloat(pg.widthMillimeters)
            let pageHeightMM = CGFloat(pg.heightMillimeters)
            guard pageWidthMM > 0, pageHeightMM > 0 else { continue }
            let pixelW: CGFloat = 1100
            let pixelH = pixelW * pageHeightMM / pageWidthMM
            guard let image = PassivePageRenderer.render(
                    strokes: strokes, template: pg.template,
                    pixelSize: CGSize(width: pixelW, height: pixelH),
                    includeTemplate: false),
                  let cgImage = image.cgImage else { continue }
            usedPages += 1

            let boxes = recognizedCharacterBoxes(in: cgImage)
            guard !boxes.isEmpty else { continue }

            // Stroke → Zeichen: Zentroid in der Box; bei Überlappung gewinnt
            // die kleinste enthaltende Box (Best-Fit).
            var assigned: [Int: [InkStroke]] = [:]
            for stroke in strokes {
                guard let centroid = strokeCentroid(stroke) else { continue }
                var bestIndex: Int? = nil
                var bestArea = CGFloat.greatestFiniteMagnitude
                for (idx, box) in boxes.enumerated() where box.rect.contains(centroid) {
                    let area = box.rect.width * box.rect.height
                    if area < bestArea {
                        bestArea = area
                        bestIndex = idx
                    }
                }
                if let bestIndex {
                    assigned[bestIndex, default: []].append(stroke)
                }
            }
            for (idx, members) in assigned where !members.isEmpty && members.count <= 6 {
                let bbox = unionBounds(of: members)
                guard bbox.width > 0.0005, bbox.height > 0.0005 else { continue }
                let widthMM = bbox.width * pageWidthMM
                let heightMM = bbox.height * pageHeightMM
                let avgStrokeW = members.reduce(0) { $0 + CGFloat($1.appearance.widthMM) }
                    / CGFloat(members.count)
                var colorCounts: [String: Int] = [:]
                for m in members { colorCounts[m.appearance.color, default: 0] += 1 }
                let color = colorCounts.max(by: { $0.value < $1.value })?.key ?? "1D1B1C"
                instances[boxes[idx].character, default: []].append(GlyphInstance(
                    strokes: members, bbox: bbox,
                    widthMM: widthMM, heightMM: heightMM,
                    strokeWidthMM: avgStrokeW, colorHex: color))
            }
        }

        var templates: [Character: Glyph] = [:]
        var totalGlyphs = 0
        for (char, list) in instances {
            if let glyph = averagedGlyph(from: list) {
                templates[char] = glyph
                totalGlyphs += list.count
            }
        }
        guard !templates.isEmpty else { return nil }
        return Result(templates: templates, glyphCount: totalGlyphs, pageCount: usedPages)
    }

    /// Mittelt alle Instanzen eines Zeichens: Mehrheits-Strokeanzahl,
    /// Strokes pro Instanz sortiert (minX, dann minY), normiert + resampelt,
    /// punktweise gemittelt.
    private static func averagedGlyph(from list: [GlyphInstance]) -> Glyph? {
        guard !list.isEmpty else { return nil }
        let poolAll = Array(list.prefix(maxInstancesPerChar))
        var counts: [Int: Int] = [:]
        for inst in poolAll { counts[inst.strokes.count, default: 0] += 1 }
        let modal = counts.max(by: { $0.value < $1.value })?.key ?? 1
        let pool = poolAll.filter { $0.strokes.count == modal }
        guard !pool.isEmpty else { return nil }

        var accumulated: [[CGPoint]]? = nil
        var widthSum: CGFloat = 0
        var heightSum: CGFloat = 0
        var strokeWSum: CGFloat = 0
        var colorCounts: [String: Int] = [:]
        var used = 0

        for inst in pool {
            let sorted = inst.strokes.sorted { a, b in
                let ba = sampleBounds(a)
                let bb = sampleBounds(b)
                if abs(ba.minX - bb.minX) > 0.004 { return ba.minX < bb.minX }
                return ba.minY < bb.minY
            }
            var strokesPts: [[CGPoint]] = []
            strokesPts.reserveCapacity(sorted.count)
            for st in sorted {
                let pts = resampled(st.samples.map(\.point), count: resampleCount).map { pt in
                    CGPoint(
                        x: (pt.x - inst.bbox.minX) / max(0.0001, inst.bbox.width),
                        y: (pt.y - inst.bbox.minY) / max(0.0001, inst.bbox.height))
                }
                strokesPts.append(pts)
            }
            if var acc = accumulated {
                guard acc.count == strokesPts.count else { continue }
                for si in acc.indices {
                    for pi in acc[si].indices {
                        acc[si][pi].x += strokesPts[si][pi].x
                        acc[si][pi].y += strokesPts[si][pi].y
                    }
                }
                accumulated = acc
            } else {
                accumulated = strokesPts
            }
            used += 1
            widthSum += inst.widthMM
            heightSum += inst.heightMM
            strokeWSum += inst.strokeWidthMM
            colorCounts[inst.colorHex, default: 0] += 1
        }

        guard var acc = accumulated, used > 0 else { return nil }
        let n = CGFloat(used)
        for si in acc.indices {
            for pi in acc[si].indices {
                acc[si][pi].x /= n
                acc[si][pi].y /= n
            }
        }
        let color = colorCounts.max(by: { $0.value < $1.value })?.key ?? "1D1B1C"
        return Glyph(strokes: acc,
                     widthMM: widthSum / n,
                     heightMM: heightSum / n,
                     strokeWidthMM: strokeWSum / n,
                     colorHex: color)
    }

    // MARK: - Zieltext setzen

    /// Setzt `text` mit den Durchschnitts-Glyphen als echte Strokes.
    /// Koordinaten seiten-normiert (x: 0…1, y: 0…1 von oben); `emHeight` ist
    /// die normierte Zeilen-/Glyphenhöhe in Seitenanteilen. Fehlende Glyphen
    /// werden als Leerzeichen-Abstand übersprungen (Experiment-Ehrlichkeit).
    static func makeStrokes(text: String, templates: [Character: Glyph],
                            origin: CGPoint, maxX: CGFloat, emHeight: CGFloat,
                            pageHeightMM: CGFloat) -> [InkStroke] {
        var out: [InkStroke] = []
        let lineHeight = emHeight * 1.45
        var x = origin.x
        var y = origin.y
        var timeBase: TimeInterval = 0

        for ch in text {
            if ch == "\n" {
                x = origin.x
                y += lineHeight
                continue
            }
            if ch == " " || ch == "\t" {
                x += emHeight * 0.5
                continue
            }
            guard let glyph = templates[ch], glyph.heightMM > 0 else {
                x += emHeight * 0.55
                continue
            }
            let aspect = glyph.widthMM / glyph.heightMM
            let glyphW = min(emHeight * 1.7,
                             max(emHeight * 0.18, emHeight * aspect))
            if x + glyphW > maxX, x > origin.x + 0.001 {
                x = origin.x
                y += lineHeight
            }
            let targetH = emHeight * 0.8
            // Strichstärke mit der Glyphen-Skalierung mitführen (gedeckelt).
            let scale = pageHeightMM > 0
                ? (emHeight * pageHeightMM) / glyph.heightMM
                : 1
            var appearance = InkAppearance()
            appearance.color = glyph.colorHex
            appearance.widthMM = max(0.15, glyph.strokeWidthMM * min(3, max(0.3, scale)))

            for strokePts in glyph.strokes {
                guard strokePts.count >= 2 else { continue }
                var samples: [StrokeSample] = []
                samples.reserveCapacity(strokePts.count)
                for (i, pt) in strokePts.enumerated() {
                    samples.append(StrokeSample(
                        x: Double(x + pt.x * glyphW),
                        y: Double(y + pt.y * targetH),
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
            x += glyphW + emHeight * 0.14
        }
        return out
    }

    // MARK: - Vision

    /// Erkennt den Text eines Bildes (für die Freihand-Auswahl als Ziel).
    static func recognizeText(in image: UIImage) -> String? {
        guard let cgImage = image.cgImage else { return nil }
        let lines = recognizedLines(in: cgImage)
        let joined = lines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    private static func recognizedLines(in cgImage: CGImage) -> [String] {
        #if canImport(Vision)
        return recognizedObservations(in: cgImage).compactMap {
            $0.topCandidates(1).first?.string
        }
        #else
        return []
        #endif
    }

    /// Zeichen + Boxen (seiten-normiert, x→rechts, y→von oben), leicht
    /// aufgeweitet, damit Punkte/Zentroiden der echten Striche sicher
    /// zugeordnet werden (Vision-Boxen sind oft enger als die Tinte).
    private static func recognizedCharacterBoxes(in cgImage: CGImage)
        -> [(character: Character, rect: CGRect)] {
        #if canImport(Vision)
        var out: [(Character, CGRect)] = []
        for observation in recognizedObservations(in: cgImage) {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            for idx in text.indices {
                let ch = text[idx]
                guard ch != " ", ch != "\t" else { continue }
                let rectObservation: VNRectangleObservation?
                do {
                    rectObservation = try candidate.boundingBox(for: idx..<text.index(after: idx))
                } catch {
                    rectObservation = nil
                }
                guard let rectObservation else { continue }
                let bb = rectObservation.boundingBox
                // Vision: normiert, Ursprung LINKS-UNTEN → Seite: y von oben.
                let rect = CGRect(x: bb.minX, y: 1 - bb.maxY,
                                  width: bb.width, height: bb.height)
                let expanded = rect.insetBy(dx: -rect.width * 0.35,
                                            dy: -rect.height * 0.22)
                out.append((ch, expanded))
            }
        }
        return out
        #else
        return []
        #endif
    }

    #if canImport(Vision)
    private static func recognizedObservations(in cgImage: CGImage)
        -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        return request.results ?? []
    }
    #endif

    // MARK: - Geometrie-Helfer

    private static func isHandwritingStroke(_ stroke: InkStroke) -> Bool {
        !stroke.isText && !stroke.isImage && !stroke.isTable && !stroke.isNote
            && stroke.shape == nil
            && stroke.samples.count >= 2
            && (stroke.tool == .fineliner || stroke.tool == .pencil)
    }

    private static func strokeCentroid(_ stroke: InkStroke) -> CGPoint? {
        let samples = stroke.samples
        guard !samples.isEmpty else { return nil }
        let stride = max(1, samples.count / 64)
        var sx: Double = 0
        var sy: Double = 0
        var n = 0
        var i = 0
        while i < samples.count {
            sx += samples[i].x
            sy += samples[i].y
            n += 1
            i += stride
        }
        guard n > 0 else { return nil }
        return CGPoint(x: CGFloat(sx / Double(n)), y: CGFloat(sy / Double(n)))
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

    private static func unionBounds(of strokes: [InkStroke]) -> CGRect {
        var result = CGRect.null
        for s in strokes {
            result = result.union(sampleBounds(s))
        }
        return result.isNull ? .zero : result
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
