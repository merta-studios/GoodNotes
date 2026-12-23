import UIKit

/// V227 (#8): Nicht-editierbare, aber selektierbare TextView für den Chatverlauf
/// (Apple-Textmarkierung mit blauem Cursor/Tint, Kopieren). Ersetzt die früheren
/// `UILabel`s, die keine Textauswahl erlaubten. `numberOfLines` ist ein reiner
/// Kompatibilitäts-Platzhalter für die bestehenden Aufrufstellen (TextViews
/// umbrechen immer mehrzeilig).
final class ChatSelectableTextView: UITextView, UITextViewDelegate {
    var onOpenLink: ((URL) -> Void)?
    /// V236 (#1): Host zeigt den „Fertig“-Knopf, solange irgendwo im Chat
    /// eine Markierung existiert (native System-Markierung, immer aktiv).
    var onSelectionChange: ((ChatSelectableTextView) -> Void)?
    // V234 (#3d): Die Auswahl bleibt immer IN dieser TextView (In-Place-
    // Markierung wie in anderen KI-Apps) — kein Umschalten auf eine
    // Gesamt-Transkript-Ansicht mehr. Deshalb kein onSelectionChange-Hook.

    var numberOfLines: Int {
        get { 0 }
        set { }
    }

    init() {
        super.init(frame: .zero, textContainer: nil)
        configureSelectable()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureSelectable()
    }

    private func configureSelectable() {
        isEditable = false
        // V236 (#1) / V237 (#1): IMMER selektierbar — die native System-
        // Markierung (Lupe, Griffe, Ziehen zum Erweitern) ist der
        // zuverlässige Weg. Der eigene Long-Press-Select-All (V235/V236)
        // kollidierte mit der nativen Geste und ist entfernt (V237);
        // Scrollen bleibt Sache des Chat-ScrollView-Pans, dessen
        // `delaysContentTouches` dem Inhalt Vorrang gibt (Standard-iOS).
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        tintColor = .systemBlue
        delegate = self
        adjustsFontForContentSizeCategory = false
        // V228 (#5d): KEIN `.staticText`-Trait — der behinderte die
        // Textauswahl-Gesten (Markieren/Kopieren) spürbar.
        // V237 (#1): Bewusst KEIN eigener Long-Press-Recognizer — die native
        // Auswahl-Geste der TextView bleibt allein zuständig.
    }

    /// V236 (#1): „Fertig“-Knopf des Hosts an Auswahländerungen koppeln.
    func textViewDidChangeSelection(_ textView: UITextView) {
        onSelectionChange?(self)
    }

    // V227: Moderne UITextItem-API (iOS 17+) statt des deprecated
    // `shouldInteractWith`-Delegates (dessen `UITextItemInteraction.link`
    // im aktuellen SDK nicht mehr existiert).
    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                  defaultAction: UIAction) -> UIAction? {
        if case .link(let url) = textItem.content {
            onOpenLink?(url)
            return nil
        }
        return defaultAction
    }
}

// V226 (#7e/#8): Nativer Markdown-Renderer für KI-Antworten — „Markdown rendern
// (Tabellen, Listen, Mathematik, alles … richtig)\": Überschriften, Absätze,
// fett/kursiv/durchgestrichen/Inline-Code, Links, Aufzählungs-/Nummernlisten
// (verschachtelt), Tabellen, Code-Blöcke, Zitate, Trennlinien und eine
// TeX-Mathe-Subset (frac, sqrt, Hoch-/Tiefstellen, griechische Buchstaben,
// Summen/Integrale, gängige Operatoren). Zusätzlich der „magische\" Reveal:
// eine Kreismaske von oben links wachsend bis zur Ecke unten rechts (#8).

// MARK: - Mathe-Typesetter (TeX-Subset → NSAttributedString)

enum MathTypesetter {
    /// Bekannte Symbole (TeX → Unicode).
    private static let symbols: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ",
        "sigma": "σ", "tau": "τ", "upsilon": "υ", "phi": "φ", "chi": "χ",
        "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "times": "×", "div": "÷", "pm": "±", "mp": "∓", "cdot": "·",
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "propto": "∝",
        "infty": "∞", "to": "→", "rightarrow": "→", "leftarrow": "←",
        "Rightarrow": "⇒", "Leftrightarrow": "⇔", "mapsto": "↦",
        "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆",
        "cup": "∪", "cap": "∩", "emptyset": "∅", "forall": "∀", "exists": "∃",
        "sum": "∑", "prod": "∏", "int": "∫", "oint": "∮",
        "degree": "°", "ldots": "…", "cdots": "⋯", "dots": "…",
        "angle": "∠", "perp": "⊥", "parallel": "∥", "partial": "∂",
        "nabla": "∇", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ",
        "quad": " ", "qquad": "  ",
        "lvert": "|", "rvert": "|", "lVert": "‖", "rVert": "‖",
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋",
        "ell": "ℓ", "hbar": "ℏ", "circ": "∘", "star": "⋆", "ast": "∗",
        "oplus": "⊕", "ominus": "⊖", "otimes": "⊗",
        "prime": "′", "dagger": "†", "S": "§", "%": "%", "&": "&",
        "backslash": "\\", "{": "{", "}": "}",
    ]

    /// Serifen-Standardschrift (kursiv für Variablen, aufrecht für Ziffern).
    private static func serif(_ size: CGFloat, italic: Bool) -> UIFont {
        let names = italic
            ? ["TimesNewRomanPS-ItalicMT", "TimesNewRoman-Italic", "Times-Italic"]
            : ["TimesNewRomanPSMT", "TimesNewRoman", "Times-Roman"]
        for n in names {
            if let f = UIFont(name: n, size: size) { return f }
        }
        return italic ? UIFont.italicSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
    }

    /// Rendert eine TeX-Teilmenge als Attributed String (Inline, eine Zeile).
    static func render(_ tex: String, size: CGFloat, color: UIColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        append(tex, size: size, color: color, into: out)
        adaptLineHeights(out)
        return out
    }

    /// V228 (#5g): Brüche/Wurzeln sind hohe Bild-Anhänge — ihre Zeile muss
    /// entsprechend hoch werden, sonst werden sie oben/unten abgeschnitten
    /// („nicht vollständig sichtbar"). Für jeden Absatz wird die
    /// Mindest-Zeilenhöhe auf die größte Attachment-Ausdehnung gesetzt.
    /// Sammeln und Anwenden getrennt, damit die Enumeration stabil bleibt.
    static func adaptLineHeights(_ s: NSMutableAttributedString) {
        guard s.length > 0 else { return }
        let full = NSRange(location: 0, length: s.length)
        var jobs: [(range: NSRange, needed: CGFloat)] = []
        s.enumerateAttribute(.paragraphStyle, in: full) { _, range, _ in
            var needed: CGFloat = 0
            s.enumerateAttributes(in: range) { attrs, _, _ in
                guard let font = attrs[.font] as? UIFont else { return }
                needed = max(needed, font.lineHeight)
                if let att = attrs[.attachment] as? NSTextAttachment {
                    let top = att.bounds.origin.y + att.bounds.height
                    let bottom = max(0, -att.bounds.origin.y)
                    needed = max(needed, top + max(bottom, font.descender))
                }
            }
            if needed > 0 { jobs.append((range, needed)) }
        }
        for (range, needed) in jobs {
            let style: NSMutableParagraphStyle
            if let existing = s.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle {
                style = existing.mutableCopy() as! NSMutableParagraphStyle
            } else {
                style = NSMutableParagraphStyle()
            }
            if needed > style.minimumLineHeight {
                style.minimumLineHeight = ceil(needed)
                s.addAttribute(.paragraphStyle, value: style, range: range)
            }
        }
    }

    // Zeichenweises Parsen mit Positionsindex.
    private static func append(_ s: String, size: CGFloat, color: UIColor,
                               into out: NSMutableAttributedString) {
        var i = s.startIndex
        func peek() -> Character? { i < s.endIndex ? s[i] : nil }
        func advance() { i = s.index(after: i) }
        /// Liest `{...}`-Gruppe (balance-aware, OHNE die äußeren Klammern) ODER
        /// ein Einzelzeichen. V227 (#8): Früher blieb die öffnende Klammer im
        /// Ergebnis („{}"-Müll bei `\frac{}{}`, `A = {}`, `\text{…}`).
        func readGroup() -> String {
            guard let c = peek() else { return "" }
            if c != "{" {
                advance()
                return String(c)
            }
            advance() // öffnende Klammer konsumieren (nicht mitlesen!)
            var depth = 1
            var res = ""
            while let ch = peek() {
                if ch == "{" {
                    depth += 1
                    res.append(ch)
                    advance()
                    continue
                }
                if ch == "}" {
                    depth -= 1
                    advance()
                    if depth == 0 { break }
                    res.append(ch)
                    continue
                }
                res.append(ch)
                advance()
            }
            return res
        }
        func run(_ text: String, _ font: UIFont) {
            out.append(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color
            ]))
        }

        while let c = peek() {
            switch c {
            case "\\":
                advance()
                var cmd = ""
                while let ch = peek(), ch.isLetter {
                    cmd.append(ch)
                    advance()
                }
                if cmd.isEmpty {
                    // Escaped literal (\{, \%, \$ …)
                    if let ch = peek() { run(String(ch), serif(size, italic: false)); advance() }
                    continue
                }
                switch cmd {
                case "frac", "dfrac", "tfrac":
                    let num = readGroup()
                    let den = readGroup()
                    let frac = makeFractionImage(
                        numerator: render(num, size: size * 0.92, color: color),
                        denominator: render(den, size: size * 0.92, color: color),
                        fontSize: size, color: color)
                    out.append(NSAttributedString(attachment: frac))
                case "sqrt":
                    // Optionaler Wurzelexponent `\sqrt[3]{x}` überspringen.
                    if peek() == "[" {
                        while let ch = peek(), ch != "]" { advance() }
                        if peek() == "]" { advance() }
                    }
                    let arg = readGroup()
                    let img = makeSqrtImage(content: render(arg, size: size * 0.95, color: color),
                                            fontSize: size, color: color)
                    out.append(NSAttributedString(attachment: img))
                case "text", "textbf", "textit", "textrm", "mathrm", "operatorname", "mbox":
                    // V227 (#8): `\text{…}` & Co. rendern ihren Inhalt aufrecht
                    // (vorher mit führender `{` + sichtbaren Klammern).
                    let arg = readGroup()
                    let rendered = render(arg, size: size, color: color)
                    let m = NSMutableAttributedString(attributedString: rendered)
                    if cmd == "textbf" || cmd == "textit" {
                        let font = cmd == "textbf"
                            ? serif(size, italic: false).bold()
                            : serif(size, italic: true)
                        m.addAttribute(.font, value: font,
                                       range: NSRange(location: 0, length: m.length))
                    }
                    out.append(m)
                case "left", "right":
                    if let ch = peek() {
                        run(String(ch == "(" || ch == ")" || ch == "[" || ch == "]" || ch == "{" || ch == "}" ? ch : " "),
                            serif(size * 1.15, italic: false))
                        advance()
                    }
                case "begin", "end":
                    // Umgebungen (`matrix`, `cases`, …): nur den Namen schlucken,
                    // Inhalt läuft normal weiter (kein `\\begin{…}`-Müll).
                    _ = readGroup()
                case "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits",
                     "color", "textcolor":
                    if cmd == "textcolor" { _ = readGroup() }
                    if cmd == "color" { _ = readGroup() }
                case "overline", "underline", "hat", "vec", "bar", "tilde", "widehat", "widetilde":
                    let arg = readGroup()
                    let rendered = render(arg, size: size, color: color)
                    let m = NSMutableAttributedString(attributedString: rendered)
                    if cmd == "overline" || cmd == "underline" {
                        m.addAttribute(.underlineStyle,
                                       value: NSUnderlineStyle.single.rawValue,
                                       range: NSRange(location: 0, length: m.length))
                    }
                    out.append(m)
                default:
                    if let sym = symbols[cmd] {
                        let big = ["sum", "prod", "int", "oint"].contains(cmd)
                        run(sym, serif(big ? size * 1.5 : size, italic: false))
                    } else {
                        // V227 (#8): Unbekannte Befehle NICHT als `\befehl` zeigen
                        // (umgedrehter Slash war sichtbar). Ihr Argument (falls
                        // vorhanden) wird gerendert, sonst ein Leerzeichen.
                        if peek() == "{" {
                            let arg = readGroup()
                            out.append(render(arg, size: size, color: color))
                        } else {
                            run(" ", serif(size, italic: false))
                        }
                    }
                }
            case "{":
                // Freie Gruppe: Inhalt rendern, Klammern sind unsichtbar
                // (`A = {}` → „A =", `{x+y}` → „x+y").
                let group = readGroup()
                out.append(render(group, size: size, color: color))
            case "}":
                // Verwaiste schließende Klammer: schlucken statt zeigen.
                advance()
            case "^", "_":
                advance()
                let arg = readGroup()
                let sub = render(arg, size: size * 0.7, color: color)
                let m = NSMutableAttributedString(attributedString: sub)
                m.addAttribute(.baselineOffset,
                               value: c == "^" ? size * 0.32 : -size * 0.18,
                               range: NSRange(location: 0, length: m.length))
                out.append(m)
            case " ", "\t":
                run(" ", serif(size, italic: false))
                advance()
            default:
                if c.isNumber || "+-=<>()[]{},.;:!?/|*·…".contains(c) {
                    run(String(c), serif(size, italic: false))
                } else {
                    run(String(c), serif(size, italic: true))
                }
                advance()
            }
        }
    }

    // MARK: - Bild-Attachments (Bruch, Wurzel)

    private static func makeFractionImage(numerator: NSAttributedString,
                                          denominator: NSAttributedString,
                                          fontSize: CGFloat,
                                          color: UIColor) -> NSTextAttachment {
        let pad: CGFloat = 3
        let numW = ceil(numerator.size().width)
        let denW = ceil(denominator.size().width)
        let numH = ceil(numerator.size().height)
        let denH = ceil(denominator.size().height)
        let barH: CGFloat = max(1, fontSize * 0.055)
        let w = max(numW, denW) + pad * 2
        let h = numH + barH + denH + pad * 2
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { _ in
            UIColor.clear.setFill()
            let numRect = CGRect(x: (w - numW) / 2, y: pad, width: numW, height: numH)
            numerator.draw(in: numRect)
            // V227 (#8): Bruchstrich in der Textfarbe — nicht hartes Weiß
            // (reißt bei gedimmter/gefärbter Mathe sichtbar aus dem Satz).
            color.setFill()
            let barY = pad + numH + barH / 2
            UIBezierPath(rect: CGRect(x: pad, y: barY - barH / 2,
                                      width: w - pad * 2, height: barH)).fill()
            let denRect = CGRect(x: (w - denW) / 2, y: pad + numH + barH, width: denW, height: denH)
            denominator.draw(in: denRect)
        }
        let att = NSTextAttachment()
        att.image = img
        // V228 (#5g): Bruchstrich auf die mathematische Achse (~22 % der
        // Schriftgröße über der Grundlinie) legen statt fast auf die Linie —
        // sonst klebt der Bruch über dem Text und wird beschnitten.
        let barCenterFromBottom = h - (pad + numH + barH / 2)
        att.bounds = CGRect(x: 0, y: fontSize * 0.22 - barCenterFromBottom, width: w, height: h)
        return att
    }

    private static func makeSqrtImage(content: NSAttributedString,
                                      fontSize: CGFloat,
                                      color: UIColor) -> NSTextAttachment {
        let pad: CGFloat = 3
        let tickW = fontSize * 0.55
        let cW = ceil(content.size().width)
        let cH = ceil(content.size().height)
        let w = tickW + cW + pad * 2
        let h = cH + fontSize * 0.32
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { _ in
            // V227 (#8): Wurzelstrich in der Textfarbe (s. o. Bruchstrich).
            color.setStroke()
            let lineW = max(1, fontSize * 0.055)
            let path = UIBezierPath()
            let baseY = h - fontSize * 0.18
            path.move(to: CGPoint(x: pad * 0.5, y: baseY - fontSize * 0.18))
            path.addLine(to: CGPoint(x: pad * 0.5 + tickW * 0.28, y: baseY - fontSize * 0.06))
            path.addLine(to: CGPoint(x: pad * 0.5 + tickW * 0.55, y: baseY))
            path.addLine(to: CGPoint(x: pad * 0.5 + tickW, y: fontSize * 0.14 + lineW / 2))
            path.addLine(to: CGPoint(x: w - pad * 0.5, y: fontSize * 0.14 + lineW / 2))
            path.lineWidth = lineW
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
            content.draw(in: CGRect(x: tickW + pad, y: h - fontSize * 0.18 - cH,
                                    width: cW, height: cH))
        }
        let att = NSTextAttachment()
        att.image = img
        att.bounds = CGRect(x: 0, y: -fontSize * 0.06, width: w, height: h)
        return att
    }
}

// MARK: - Tabellen-Ansicht

/// V227 (#8): Tabelle als horizontale ScrollView — Spalten bekommen ihre
/// natürliche Breite; nur wenn sie zusammen breiter als der Chat sind, wird
/// seitlich gescrollt (vertikal bleibt der Chat-Scroll verantwortlich).
final class MarkdownTableView: UIScrollView {
    /// V236 (#1): Weiterleitung der Zellen-Auswahl an den Host („Fertig“).
    var onSelectionChange: ((MarkdownTableView) -> Void)?
    private var cellLabels: [ChatSelectableTextView] = []
    private var colWidths: [CGFloat] = []
    private var rowHeights: [CGFloat] = []
    // V227 (#8): Zellen als Attributed Strings — Inline-Styles (fett/kursiv/
    // Code/Links) und Mathe-Attachments bleiben erhalten statt Plain-Text.
    private let headers: [NSAttributedString]
    private let rows: [[NSAttributedString]]
    private let fontSize: CGFloat

    init(headers: [NSAttributedString], rows: [[NSAttributedString]], fontSize: CGFloat) {
        self.headers = headers
        self.rows = rows
        self.fontSize = fontSize
        super.init(frame: .zero)
        backgroundColor = UIColor.white.withAlphaComponent(0.05)
        layer.cornerRadius = 8
        // V235 (#1): Schmalerer Rahmen (0,6 pt) — die Gitterlinien innen
        // tragen jetzt die Struktur.
        layer.borderWidth = 0.6
        layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        clipsToBounds = true
        showsHorizontalScrollIndicator = true
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = true
        bounces = true
        // V236 (#1): Standard (true) — der ScrollView wartet, bis der Pan
        // scheitert, damit die native Textauswahl in den Zellen zuverlässig
        // greift (V235s `false` ließ den Pan jede Markierung stehlen).
        delaysContentTouches = true
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        let cols = headers.count
        for (ri, row) in ([headers] + rows).enumerated() {
            // IMMER `cols` Zellen pro Zeile (unvollständige Zeilen mit "" auffüllen)
            // — sonst zeigt `cellLabels[idx]` beim Layout über das Array-Ende hinaus.
            for ci in 0..<cols {
                let l = ChatSelectableTextView()
                l.font = ri == 0
                    ? UIFont.boldSystemFont(ofSize: fontSize)
                    : UIFont.systemFont(ofSize: fontSize)
                l.textColor = .white
                // V235 (#1): Kopfzeile mit leichtem Hintergrund abgesetzt.
                l.backgroundColor = ri == 0
                    ? UIColor.white.withAlphaComponent(0.10)
                    : .clear
                l.attributedText = ci < row.count ? row[ci] : NSAttributedString(string: "")
                l.onSelectionChange = { [weak self] _ in
                    guard let self else { return }
                    self.onSelectionChange?(self)
                }
                addSubview(l)
                cellLabels.append(l)
            }
        }
    }

    /// V236 (#1): Gesamter Tabellentext (Zellen mit „ | “, Zeilen mit
    /// Zeilenumbruch) für die Zwischenablage im Auswahlmodus.
    func allTextForCopy() -> String {
        ([headers] + rows).map { row in
            row.map { $0.string }.joined(separator: " | ")
        }.joined(separator: "\n")
    }

    /// V235 (#1): Auswahl-Hervorhebung aller Zellen (Gesamt-Auswahlmodus).
    /// Kopfzellen behalten ihre Basis-Tönung darunter.
    func setSelectionHighlighted(_ highlighted: Bool) {
        let cols = headers.count
        for (idx, label) in cellLabels.enumerated() {
            if highlighted {
                label.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.28)
            } else {
                label.backgroundColor = (idx < cols)
                    ? UIColor.white.withAlphaComponent(0.10)
                    : .clear
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(headers:rows:fontSize:)") }

    /// Misst und legt aus; liefert die benötigte Höhe.
    /// V227 (#8): Spaltenbreiten aus dem natürlichen Inhalt (langsamste Spalte
    /// bestimmt die Breite), Zeilenhöhen aus dem umgebrochenen Zelltext. Passt
    /// alles in die Breite, werden die Spalten proportional auf die volle Breite
    /// gestreckt; sonst bleibt die natürliche Breite und die Tabelle scrollt
    /// waagerecht (nie senkrecht, nie gequetscht).
    func layoutCells(width: CGFloat) -> CGFloat {
        let cols = headers.count
        guard cols > 0 else { return 0 }
        let allRows = [headers] + rows
        // V235 (#1): Einheitliches großzügiges Zell-Padding.
        let hPad: CGFloat = 12
        let vPad: CGFloat = 8
        let border: CGFloat = 0.6

        // Natürliche Spaltenbreiten (einzeilig gemessen, inkl. Mathe-Attachments)
        // je Spalte.
        let minColW: CGFloat = 56
        var natural: [CGFloat] = Array(repeating: minColW, count: cols)
        for row in allRows {
            for ci in 0..<cols {
                let attr: NSAttributedString = ci < row.count
                    ? row[ci] : NSAttributedString(string: "")
                natural[ci] = max(natural[ci], ceil(attr.size().width) + hPad * 2)
            }
        }
        let naturalTotal = natural.reduce(0, +) + border * 2
        let availInner = max(40, width - border * 2)
        if naturalTotal <= width {
            let sum = natural.reduce(0, +)
            let scale = sum > 0 ? availInner / sum : 1
            colWidths = natural.map { floor($0 * scale) }
            // Rundungsrest auf die letzte Spalte, damit die Tabelle bündig endet.
            let used = colWidths.reduce(0, +)
            if !colWidths.isEmpty {
                colWidths[colWidths.count - 1] += availInner - used
            }
        } else {
            colWidths = natural
        }
        let contentW = colWidths.reduce(0, +) + border * 2

        // Zeilenhöhen = max Zellhöhe pro Zeile (bei dieser Spaltenbreite).
        rowHeights = []
        for row in allRows {
            var h: CGFloat = 0
            for ci in 0..<cols {
                let attr: NSAttributedString = ci < row.count
                    ? row[ci] : NSAttributedString(string: "")
                let cellW = max(20, colWidths[ci] - hPad * 2)
                let sz = attr.boundingRect(
                    with: CGSize(width: cellW, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil)
                h = max(h, ceil(sz.height) + vPad * 2)
            }
            // V235 (#1): Mindest-Zeilenhöhe ~34 pt.
            rowHeights.append(max(34, h))
        }

        var y: CGFloat = border
        var idx = 0
        for (ri, _) in allRows.enumerated() {
            var x: CGFloat = border
            for ci in 0..<cols {
                cellLabels[idx].frame = CGRect(
                    x: x + hPad, y: y + vPad,
                    width: max(1, colWidths[ci] - hPad * 2),
                    height: max(1, rowHeights[ri] - vPad * 2))
                idx += 1
                x += colWidths[ci]
            }
            y += rowHeights[ri]
        }
        // V235 (#1): Feines Gitter — 0,6-pt-Linien (weiß 16 %) zwischen allen
        // Spalten und Zeilen (die Linie unter dem Header bleibt kräftiger).
        let gridColor = UIColor.white.withAlphaComponent(0.16)
        func gridLine(tag: Int) -> UIView {
            if let existing = viewWithTag(tag) { return existing }
            let v = UIView()
            v.tag = tag
            v.backgroundColor = gridColor
            v.isUserInteractionEnabled = false
            addSubview(v)
            return v
        }
        let totalHPreGrid = y + border
        var gx: CGFloat = border
        for ci in 0..<max(0, cols - 1) {
            gx += colWidths[ci]
            let v = gridLine(tag: 1000 + ci)
            v.frame = CGRect(x: gx - 0.3, y: border, width: 0.6, height: max(0, totalHPreGrid - border * 2))
        }
        var gy: CGFloat = border
        for ri in 0..<max(0, allRows.count - 1) {
            gy += rowHeights[ri]
            let v = gridLine(tag: 2000 + ri)
            if ri == 0 { v.backgroundColor = UIColor.white.withAlphaComponent(0.28) }
            v.frame = CGRect(x: border, y: gy - 0.3, width: max(0, contentW - border * 2), height: 0.6)
        }
        let totalH = y + border
        contentSize = CGSize(width: contentW, height: totalH)
        contentOffset = CGPoint(
            x: min(max(0, contentOffset.x), max(0, contentW - width)),
            y: 0)
        return totalH
    }
}

// MARK: - Markdown-Nachrichtenansicht

final class MarkdownMessageView: UIView, UIGestureRecognizerDelegate {
    private var blocks: [(view: UIView, spacing: CGFloat)] = []
    private let markdown: String

    /// V228 (#5d): Roher Markdown-Text für „Nachricht kopieren".
    var plainTextForCopy: String { markdown }
    private var lastWidth: CGFloat = 0
    private var laidOutHeight: CGFloat = 0
    /// V243 (#2): Eine einzige,魔 durchgehende `UITextView` mit dem kompletten
    /// Plaintext dieser Nachricht. Die gerenderten Markdown-Blöcke liegen als
    /// rein visuelles Overlay darüber; die Layout-Höhe kommt weiterhin exakt
    /// aus `layoutBlocks`, sodass sich am Aussehen nichts ändert. Beim
    /// Long-Press auf den Text wird selectionOverlay aktiv (einziger
    /// First-Responder) → die System-Auswahl kann über ALLE Zeilen, Blöcke,
    /// Tabellen und Absätze hinweg markieren statt nur innerhalb eines
    /// einzelnen Markdown-Fragments.
    private let selectionTextView = ChatSelectableTextView()
    private var selectionOverlayVisible = false
    private var selectionGesture: UILongPressGestureRecognizer?
    private var lastSelectionWidth: CGFloat = 0
    private var builtPlainText: String = ""
    private var markdownBlocksHidden = false
    /// V234 (#3a): Während einer Live-Größenänderung des Weltkugel-Fensters
    /// wird das teure Neuvermessen aller Blöcke (`layoutBlocks`) aufgeschoben.
    /// `preferredHeight` liefert in dieser Phase die zuletzt gültige Höhe,
    /// `layoutSubviews` bleibt billig; am Gestenende setzt das Host-Fenster
    /// das Flag zurück und löst ein einmaliges finales Layout aus.
    var defersContentLayout = false {
        didSet {
            if defersContentLayout != oldValue && !defersContentLayout {
                setNeedsLayout()
            }
        }
    }
    var onOpenLink: ((URL) -> Void)? {
        didSet { propagateLinkHandler() }
    }

    /// V227 (#8): Link-Taps der selektierbaren TextViews ans Host-Fenster melden.
    private func propagateLinkHandler() {
        func visit(_ view: UIView) {
            if let textView = view as? ChatSelectableTextView {
                textView.onOpenLink = onOpenLink
            }
            for sub in view.subviews { visit(sub) }
        }
        for sub in subviews { visit(sub) }
    }

    /// V235 (#1): Gesamt-Auswahlmodus dieser Nachricht ein-/ausschalten —
    /// TextViews werden (de)aktiv selektierbar, Tabellen zeigen ihre
    /// Auswahl-Hervorhebung. Ausschalten kollabiert zusätzlich alle
    /// Markierungen (siehe `clearSelections`).
    /// V236 (#1): Sobald irgendwo in dieser Nachricht eine Markierung
    /// entsteht/vergeht, meldet sich die View beim Host („Fertig“-Sichtbarkeit).
    var onSelectionChange: (() -> Void)? {
        didSet { wireSelectionCallbacks() }
    }

    private func wireSelectionCallbacks() {
        func visit(_ view: UIView) {
            if let tv = view as? ChatSelectableTextView {
                tv.onSelectionChange = { [weak self] _ in self?.onSelectionChange?() }
            } else if let table = view as? MarkdownTableView {
                table.onSelectionChange = { [weak self] _ in self?.onSelectionChange?() }
            }
            for sub in view.subviews { visit(sub) }
        }
        for sub in subviews { visit(sub) }
    }

    /// V238 (#1): Alle Block-TextViews in Lesereihenfolge — für die
    /// Verlauf-weite Auswahl im Globe-Fenster (Halten+Ziehen über
    /// Nachrichtengrenzen). Die Reihenfolge folgt der Subview-Hierarchie
    /// (Blöcke werden nacheinander aufgebaut/angeordnet).
    var allTextViews: [UITextView] {
        return [selectionTextView]
    }

    func setSelectionMode(_ enabled: Bool) {
        // V243 (#2): Der Modus schaltet die durchgehende Auswahl-TextView
        // ein/aus und hebt Tabellen hervor. Kein Layout-Wechsel im Normalmodus.
        func visit(_ view: UIView) {
            if let table = view as? MarkdownTableView {
                table.setSelectionHighlighted(enabled)
            }
            for sub in view.subviews { visit(sub) }
        }
        for sub in subviews where sub !== selectionTextView { visit(sub) }
        if !enabled { exitWholeMessageSelection(); clearSelections() }
    }

    /// V236 (#1): Existiert in dieser Nachricht irgendwo eine Markierung?
    func hasActiveSelection() -> Bool {
        selectionOverlayVisible && selectionTextView.selectedRange.length > 0
    }

    /// V235 (#1): Markiert den Inhalt des Long-Press-Ankers komplett. Bei
    /// TextViews volle Zeichenauswahl (Start am Wort unter dem Finger wird
    /// von der System-Auswahl übernommen); Tabellen sind über den Modus
    /// bereits hervorgehoben.
    func selectAllText(in anchor: UIView) {
        enterWholeMessageSelection()
        let len = (selectionTextView.text as NSString).length
        selectionTextView.selectedRange = NSRange(location: 0, length: len)
    }

    /// V234 (#3d): Kollabiert jede aktive Textmarkierung in den Block-TextViews
    /// (die Auswahl lebt immer in der jeweiligen Nachricht selbst — In-Place-
    /// Markierung ohne Gesamt-Transkript-Swap).
    func clearSelections() {
        selectionTextView.selectedRange = NSRange(location: 0, length: 0)
        if selectionOverlayVisible { exitWholeMessageSelection() }
    }

    init(markdown: String) {
        self.markdown = markdown
        super.init(frame: .zero)
        backgroundColor = .clear
        rebuild()
        setupWholeMessageSelection()
    }

    // MARK: - V243 (#2): Durchgehende Auswahl über die GANZE Nachricht

    /// Der gerenderte Markdown-Block besteht aus vielen kleinen `UITextView`s
    /// (eine pro Absatz/Listenzeile/Tabellenzelle/Mathe-Formel), was die
    /// System-Auswahl auf einzelne Zeilen beschränkte. Eine vollständige
    /// `ChatSelectableTextView` übernimmt auf Long-Press die Auswahl: Layout
    /// und Darstellung bleiben 1:1 erhalten, aber der Nutzer kann von der
    /// ersten bis zur letzten Zeile durchgehend markieren.
    private func setupWholeMessageSelection() {
        builtPlainText = plainTextForMarkdownSelection(markdown)
        selectionTextView.text = builtPlainText
        selectionTextView.font = UIFont.systemFont(ofSize: 16)
        selectionTextView.textColor = .white
        // Nicht `isHidden`, sondern alpha 0.02 + interaction OFF: so übernimmt
        // beim Long-Press EXACT diese TextView die native System-Lupe und die
        // blauen Auswahlgriffe für die ganze Nachricht (kein Konflikt mit den
        // vielen kleinen Block-TextViews darunter).
        selectionTextView.isHidden = false
        selectionTextView.alpha = 0.02
        selectionTextView.isUserInteractionEnabled = false
        selectionTextView.backgroundColor = .clear
        selectionTextView.textContainerInset = .zero
        selectionTextView.onOpenLink = { [weak self] url in self?.onOpenLink?(url) }
        selectionTextView.onSelectionChange = { [weak self] _ in
            self?.onSelectionChange?()
        }
        addSubview(selectionTextView)
        bringSubviewToFront(selectionTextView)
        let longPress = UILongPressGestureRecognizer(
            target: self, action: #selector(beginWholeMessageSelection(_:)))
        longPress.minimumPressDuration = 0.35
        longPress.cancelsTouchesInView = false
        longPress.delegate = self
        addGestureRecognizer(longPress)
        selectionGesture = longPress
    }

    private func plainTextForMarkdownSelection(_ md: String) -> String {
        var out: [String] = []
        var inCode = false
        for rawLine in md.components(separatedBy: "\n") {
            var line = rawLine
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCode.toggle(); continue }
            if !inCode {
                line = line.replacingOccurrences(of: "\\", with: "")
                          .replacingOccurrences(of: "[", with: "")
                          .replacingOccurrences(of: "]", with: "")
                          .replacingOccurrences(of: "(", with: "")
                          .replacingOccurrences(of: ")", with: "")
            }
            // Tabellen-Trennzeichen ausblenden, Inhalt behalten.
            if !inCode, trimmed.hasPrefix("|") {
                line = line.replacingOccurrences(of: "|", with: "  ")
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    @objc private func beginWholeMessageSelection(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        enterWholeMessageSelection(at: gesture.location(in: self))
    }

    func enterWholeMessageSelection(at point: CGPoint? = nil) {
        guard !selectionOverlayVisible else { return }
        selectionOverlayVisible = true
        markdownBlocksHidden = true
        for sub in subviews where sub !== selectionTextView { sub.isHidden = true }
        selectionTextView.frame = CGRect(x: 0, y: 0, width: max(20, bounds.width),
                                         height: max(20, laidOutHeight))
        selectionTextView.alpha = 1
        selectionTextView.isUserInteractionEnabled = true
        selectionTextView.becomeFirstResponder()
        bringSubviewToFront(selectionTextView)
        if let point {
            let tapped = selectionTextView.closestPosition(to: point)
            if let tapped {
                selectionTextView.selectedTextRange = selectionTextView.textRange(
                    from: tapped, to: tapped)
            }
        }
        onSelectionChange?()
    }

    func exitWholeMessageSelection() {
        let wasVisible = selectionOverlayVisible
        selectionOverlayVisible = false
        selectionTextView.resignFirstResponder()
        selectionTextView.selectedRange = NSRange(location: 0, length: 0)
        selectionTextView.alpha = 0.02
        selectionTextView.isUserInteractionEnabled = false
        if wasVisible {
            markdownBlocksHidden = false
            for sub in subviews where sub !== selectionTextView { sub.isHidden = false }
            onSelectionChange?()
        }
    }

    var isWholeMessageSelectionActive: Bool { selectionOverlayVisible }

    required init?(coder: NSCoder) { fatalError("init(markdown:)") }

    /// Benötigte Höhe für eine gegebene Breite (setzt die Frames als Nebenwirkung).
    func preferredHeight(for width: CGFloat) -> CGFloat {
        if !defersContentLayout && abs(width - lastWidth) > 0.5 {
            layoutBlocks(width: width)
        }
        return laidOutHeight
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !defersContentLayout && abs(bounds.width - lastWidth) > 0.5 {
            layoutBlocks(width: bounds.width)
        }
        if selectionOverlayVisible, abs(bounds.width - lastSelectionWidth) > 0.5 {
            lastSelectionWidth = bounds.width
            selectionTextView.frame = CGRect(x: 0, y: 0, width: max(20, bounds.width),
                                             height: max(20, laidOutHeight))
        }
    }

    // MARK: - Reveal (#8)

    /// „Antwort mit einem Sprung, aber magisch eingeblendet\": Kreismaske von
    /// oben links wachsend bis zur Ecke unten rechts, mit LANGEM weichem
    /// Verlauf zur Transparenz am Rand.
    func playReveal() {
        layer.mask = nil
        let w = max(bounds.width, laidOutHeight > 0 ? bounds.width : 1)
        let h = max(bounds.height, laidOutHeight)
        guard w > 2, h > 2 else { return }
        let diag = sqrt(w * w + h * h)
        // Maske: Radialverlauf weiß → transparent, weicher langer Übergang.
        let maskSide = max(64, diag * 2)
        let mask = CALayer()
        mask.contents = Self.revealGradientImage(size: maskSide).cgImage
        mask.contentsScale = UIScreen.main.scale
        mask.anchorPoint = .zero
        mask.position = .zero
        mask.bounds = CGRect(x: 0, y: 0, width: maskSide, height: maskSide)
        // V227 (#8): Startzustand OHNE Animation setzen, danach erst im nächsten
        // Runloop-Durchlauf eine explizite Animation starten. Die alte implizite
        // CATransaction im selben Aufruf wurde vom Compositor verworfen
        // (Start/Endzustand im selben Pass) — die Antwort erschien sofort voll.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.transform = CATransform3DMakeScale(0.03, 0.03, 1)
        layer.mask = mask
        CATransaction.commit()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.layer.mask === mask else { return }
            let animation = CABasicAnimation(keyPath: "transform")
            animation.fromValue = NSValue(caTransform3D: CATransform3DMakeScale(0.03, 0.03, 1))
            animation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            // V228 (#5e): Deutlich langsamer — die magische Einblendung darf
            // genossen werden (vorher 0,6 s = zu flott).
            animation.duration = 1.5
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            mask.add(animation, forKey: "goodnotes.chatReveal")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) { [weak self] in
            guard let self, self.layer.mask === mask else { return }
            self.layer.mask = nil
        }
    }

    /// Radialer Verlauf weiß → transparent (weiche, lange Fade-Band = „richtig
    /// schöner langer Verlauf zur Transparenz\").
    private static func revealGradientImage(size: CGFloat) -> UIImage {
        let s = CGSize(width: size, height: size)
        return UIGraphicsImageRenderer(size: s).image { ctx in
            let colors = [
                UIColor.white.cgColor,
                UIColor.white.cgColor,
                UIColor.white.withAlphaComponent(0.55).cgColor,
                UIColor.white.withAlphaComponent(0).cgColor
            ] as CFArray
            let locs: [CGFloat] = [0, 0.62, 0.84, 1]
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: colors, locations: locs) {
                ctx.cgContext.drawRadialGradient(
                    g, startCenter: .zero, startRadius: 0,
                    endCenter: .zero, endRadius: size, options: [])
            }
        }
    }

    // MARK: - Parsing

    private struct ListItem {
        var indent: Int
        var number: Int?
        var text: NSAttributedString
    }

    private func rebuild() {
        let lines = markdown.components(separatedBy: "\n")
        var idx = 0
        var i = 0
        let baseColor = UIColor.white
        let bodyFont = UIFont.systemFont(ofSize: 16)

        func inline(_ s: String, font: UIFont) -> NSAttributedString {
            return parseInline(s, font: font, color: baseColor)
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty { i += 1; continue }

            // Code-Block (fenced)
            if trimmed.hasPrefix("```") {
                // V230 (#5): Info-String auswerten — ```math / ```latex / ```tex
                // ist MATHE, kein Code (Modelle liefern Formeln häufig so; vorher
                // landete Mathe als Monospace-Code-Block = „nur Code angezeigt").
                let fenceInfo = String(trimmed.dropFirst(3))
                    .trimmingCharacters(in: .whitespaces).lowercased()
                let isMathFence = ["math", "latex", "tex"].contains(fenceInfo)
                i += 1
                var code: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                if isMathFence {
                    let l = ChatSelectableTextView()
                    l.numberOfLines = 0
                    l.textAlignment = .center
                    l.attributedText = MathTypesetter.render(
                        code.joined(separator: " "), size: 18, color: baseColor)
                    blocks.append((wrapPad(l, pad: 12), 16))
                    continue
                }
                let l = ChatSelectableTextView()
                l.numberOfLines = 0
                l.font = UIFont(name: "Menlo", size: 13.5) ?? UIFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
                l.textColor = UIColor(white: 0.92, alpha: 1)
                l.text = code.joined(separator: "\n")
                l.backgroundColor = UIColor.black.withAlphaComponent(0.35)
                l.layer.cornerRadius = 8
                l.clipsToBounds = true
                blocks.append((wrapPad(l, pad: 12), 14))
                continue
            }

            // Mathe-Block $$…$$ (ein- oder mehrzeilig; Text dahinter bleibt Text)
            if trimmed.hasPrefix("$$") {
                // V230 (#5): Die alte Logik verschluckte bei einzeiligem $$…$$
                // die FOLGENDEN Zeilen (Schleife lief weiter, bis eine Zeile auf
                // $$ endete) — Formeln erschienen gar nicht/nur als Code-Matsch.
                var rest = String(trimmed.dropFirst(2))
                var trailing = ""
                i += 1
                if let close = rest.range(of: "$$") {
                    trailing = String(rest[close.upperBound...])
                    rest = String(rest[..<close.lowerBound])
                } else {
                    while i < lines.count {
                        let t = lines[i].trimmingCharacters(in: .whitespaces)
                        i += 1
                        if let close = t.range(of: "$$") {
                            rest += " " + t[..<close.lowerBound]
                            trailing = String(t[close.upperBound...])
                            break
                        }
                        rest += " " + t
                    }
                }
                let l = ChatSelectableTextView()
                l.numberOfLines = 0
                l.textAlignment = .center
                l.attributedText = MathTypesetter.render(rest, size: 18, color: baseColor)
                // V228 (#5g): Etwas mehr Luft um den Mathe-Block, damit hohe
                // Brüche/Wurzeln nie an den Blockrändern beschnitten werden.
                blocks.append((wrapPad(l, pad: 12), 16))
                let trail = trailing.trimmingCharacters(in: .whitespaces)
                if !trail.isEmpty {
                    let p = ChatSelectableTextView()
                    p.numberOfLines = 0
                    p.font = bodyFont
                    p.textColor = baseColor
                    p.attributedText = inline(trail, font: bodyFont)
                    blocks.append((wrapPad(p, pad: 2), 12))
                }
                continue
            }

            // Mathe-Block \[…\] (Display-Schreibweise vieler Modelle)
            if trimmed.hasPrefix("\\[") {
                var rest = String(trimmed.dropFirst(2))
                var trailing = ""
                i += 1
                if let close = rest.range(of: "\\]") {
                    trailing = String(rest[close.upperBound...])
                    rest = String(rest[..<close.lowerBound])
                } else {
                    while i < lines.count {
                        let t = lines[i].trimmingCharacters(in: .whitespaces)
                        i += 1
                        if let close = t.range(of: "\\]") {
                            rest += " " + t[..<close.lowerBound]
                            trailing = String(t[close.upperBound...])
                            break
                        }
                        rest += " " + t
                    }
                }
                let l = ChatSelectableTextView()
                l.numberOfLines = 0
                l.textAlignment = .center
                l.attributedText = MathTypesetter.render(rest, size: 18, color: baseColor)
                blocks.append((wrapPad(l, pad: 12), 16))
                let trail = trailing.trimmingCharacters(in: .whitespaces)
                if !trail.isEmpty {
                    let p = ChatSelectableTextView()
                    p.numberOfLines = 0
                    p.font = bodyFont
                    p.textColor = baseColor
                    p.attributedText = inline(trail, font: bodyFont)
                    blocks.append((wrapPad(p, pad: 2), 12))
                }
                continue
            }

            // Trennlinie
            if trimmed.hasPrefix("---") || trimmed.hasPrefix("***") || trimmed.hasPrefix("___") {
                let v = UIView()
                v.backgroundColor = UIColor.white.withAlphaComponent(0.25)
                blocks.append((v, 16))
                i += 1
                continue
            }

            // Überschrift
            if trimmed.hasPrefix("#") {
                var level = 0
                for ch in trimmed { if ch == "#" { level += 1 } else { break } }
                level = min(4, max(1, level))
                var text = trimmed.drop(while: { $0 == "#" })
                if text.hasPrefix(" ") { text = text.dropFirst() }
                let sizes: [CGFloat] = [22, 19, 16.5, 14.5]
                let l = ChatSelectableTextView()
                l.numberOfLines = 0
                let headingFont = UIFont.boldSystemFont(ofSize: sizes[level - 1])
                l.font = headingFont
                l.textColor = baseColor
                l.attributedText = inline(String(text), font: headingFont)
                blocks.append((wrapPad(l, pad: 2), 12))
                i += 1
                continue
            }

            // Tabelle
            if trimmed.hasPrefix("|") && i + 1 < lines.count {
                let sep = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if sep.hasPrefix("|") && sep.contains("-") {
                    // V227 (#8): Attributed Strings behalten (Inline-Styles +
                    // Mathe), statt über `.string` alles platt zu machen.
                    func cells(_ s: String, isHeader: Bool) -> [NSAttributedString] {
                        var t = s
                        if t.hasPrefix("|") { t = String(t.dropFirst()) }
                        if t.hasSuffix("|") { t = String(t.dropLast()) }
                        let cellFont = isHeader
                            ? UIFont.boldSystemFont(ofSize: 14)
                            : UIFont.systemFont(ofSize: 14)
                        return t.components(separatedBy: "|").map {
                            parseInline($0.trimmingCharacters(in: .whitespaces),
                                        font: cellFont,
                                        color: baseColor)
                        }
                    }
                    let headers = cells(line, isHeader: true)
                    var rows: [[NSAttributedString]] = []
                    i += 2
                    while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                        rows.append(cells(lines[i], isHeader: false))
                        i += 1
                    }
                    let tv = MarkdownTableView(headers: headers, rows: rows, fontSize: 14)
                    blocks.append((tv, 16))
                    continue
                }
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var q: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var body = String(t.dropFirst())
                    if body.hasPrefix(" ") { body = String(body.dropFirst()) }
                    q.append(body)
                    i += 1
                }
                let l = ChatSelectableTextView()
                l.numberOfLines = 0
                l.font = bodyFont
                l.textColor = UIColor(white: 1, alpha: 0.78)
                l.attributedText = inline(q.joined(separator: "\n"), font: bodyFont)
                let wrapped = wrapPad(l, pad: 10)
                wrapped.layer.borderWidth = 2.5
                wrapped.layer.borderColor = UIColor.white.withAlphaComponent(0.3).cgColor
                wrapped.layer.cornerRadius = 4
                blocks.append((wrapped, 14))
                continue
            }

            // Listen (auch verschachtelt über Einrückung)
            let isBullet = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ")
            let numMatch = firstNumber(in: trimmed)
            if isBullet || numMatch != nil {
                var items: [ListItem] = []
                while i < lines.count {
                    let raw = lines[i]
                    let t = raw.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty { break }
                    let indent = raw.prefix(while: { $0 == " " }).count
                    var number: Int? = nil
                    var text: String
                    if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") {
                        text = String(t.dropFirst(2))
                    } else if let (n, rest) = firstNumber(in: t) {
                        number = n
                        text = rest
                    } else {
                        break
                    }
                    items.append(ListItem(indent: indent / 2, number: number,
                                          text: inline(text, font: bodyFont)))
                    i += 1
                }
                let stack = UIStackView()
                stack.axis = .vertical
                stack.spacing = 5
                var usedNumbered = false
                for it in items {
                    let row = ChatSelectableTextView()
                    row.numberOfLines = 0
                    row.font = bodyFont
                    row.textColor = baseColor
                    let bullet = it.number.map { "\($0). " } ?? "•  "
                    if it.number != nil { usedNumbered = true }
                    let m = NSMutableAttributedString(
                        string: String(repeating: "    ", count: it.indent) + bullet,
                        attributes: [.font: bodyFont, .foregroundColor: baseColor])
                    m.append(it.text)
                    row.attributedText = m
                    stack.addArrangedSubview(row)
                }
                _ = usedNumbered
                blocks.append((wrapPad(stack, pad: 2), 12))
                continue
            }

            // Absatz
            let l = ChatSelectableTextView()
            l.numberOfLines = 0
            l.font = bodyFont
            l.textColor = baseColor
            l.attributedText = inline(trimmed, font: bodyFont)
            blocks.append((wrapPad(l, pad: 2), 12))
            i += 1
            _ = idx
        }
    }

    private func firstNumber(in s: String) -> (Int, String)? {
        var digits = ""
        var rest = Substring(s)
        while let f = rest.first, f.isNumber {
            digits.append(f)
            rest = rest.dropFirst()
        }
        guard let n = Int(digits), rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        rest = rest.dropFirst(2)
        return (n, String(rest))
    }

    private func wrapPad(_ v: UIView, pad: CGFloat) -> UIView {
        let wrap = UIView()
        wrap.addSubview(v)
        wrap.tag = Int(pad * 100)
        return wrap
    }

    // MARK: - Inline-Parsing

    private func parseInline(_ s: String, font: UIFont, color: UIColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var i = s.startIndex

        func slice(_ from: String.Index, _ to: String.Index) -> String {
            String(s[from..<to])
        }

        while i < s.endIndex {
            let c = s[i]
            // Inline-Code
            if c == "`" {
                if let close = s.range(of: "`", range: s.index(after: i)..<s.endIndex) {
                    let code = slice(s.index(after: i), close.lowerBound)
                    out.append(NSAttributedString(string: code, attributes: [
                        .font: UIFont(name: "Menlo", size: font.pointSize - 1.5)
                            ?? UIFont.monospacedSystemFont(ofSize: font.pointSize - 1.5, weight: .regular),
                        .foregroundColor: UIColor(white: 0.95, alpha: 1),
                        .backgroundColor: UIColor.white.withAlphaComponent(0.14)
                    ]))
                    i = close.upperBound
                    continue
                }
            }
            // Fett
            if c == "*", s.index(after: i) < s.endIndex, s[s.index(after: i)] == "*",
               let close = s.range(of: "**", range: s.index(i, offsetBy: 2)..<s.endIndex) {
                let inner = slice(s.index(i, offsetBy: 2), close.lowerBound)
                let b = parseInline(inner, font: font, color: color)
                let m = NSMutableAttributedString(attributedString: b)
                m.addAttribute(.font, value: font.withSize(font.pointSize).bold(),
                               range: NSRange(location: 0, length: m.length))
                out.append(m)
                i = close.upperBound
                continue
            }
            // Kursiv
            if c == "*", let close = s.range(of: "*", range: s.index(after: i)..<s.endIndex),
               close.lowerBound > s.index(after: i) {
                let inner = slice(s.index(after: i), close.lowerBound)
                let b = parseInline(inner, font: font, color: color)
                let m = NSMutableAttributedString(attributedString: b)
                m.addAttribute(.font, value: font.italic(), range: NSRange(location: 0, length: m.length))
                out.append(m)
                i = close.upperBound
                continue
            }
            // Durchgestrichen
            if c == "~", s.index(after: i) < s.endIndex, s[s.index(after: i)] == "~",
               let close = s.range(of: "~~", range: s.index(i, offsetBy: 2)..<s.endIndex) {
                let inner = slice(s.index(i, offsetBy: 2), close.lowerBound)
                let b = parseInline(inner, font: font, color: color)
                let m = NSMutableAttributedString(attributedString: b)
                m.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                               range: NSRange(location: 0, length: m.length))
                out.append(m)
                i = close.upperBound
                continue
            }
            // Link [text](url)
            if c == "[", let tclose = s.range(of: "]", range: s.index(after: i)..<s.endIndex),
               tclose.upperBound < s.endIndex, s[tclose.upperBound] == "(",
               let uclose = s.range(of: ")", range: s.index(after: tclose.upperBound)..<s.endIndex) {
                let text = slice(s.index(after: i), tclose.lowerBound)
                let urlStr = slice(tclose.upperBound, uclose.lowerBound)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "()<>"))
                let attr = parseInline(text, font: font, color: color)
                let m = NSMutableAttributedString(attributedString: attr)
                m.addAttribute(.foregroundColor, value: UIColor.systemBlue, range: NSRange(location: 0, length: m.length))
                m.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue,
                               range: NSRange(location: 0, length: m.length))
                if let u = URL(string: urlStr) {
                    m.addAttribute(.link, value: u, range: NSRange(location: 0, length: m.length))
                }
                out.append(m)
                i = uclose.upperBound
                continue
            }
            // Inline-Mathe \(…\) und \[…\] (V230 #5: die Abgrenzungen liefern
            // Modelle oft statt $…$ — vorher standen sie roh wie Code da).
            if c == "\\", s.index(after: i) < s.endIndex {
                let n = s[s.index(after: i)]
                if n == "(", let close = s.range(of: "\\)", range: s.index(after: s.index(after: i))..<s.endIndex) {
                    let tex = slice(s.index(i, offsetBy: 2), close.lowerBound)
                    out.append(MathTypesetter.render(tex, size: font.pointSize + 1, color: color))
                    i = close.upperBound
                    continue
                }
                if n == "[", let close = s.range(of: "\\]", range: s.index(after: s.index(after: i))..<s.endIndex) {
                    let tex = slice(s.index(i, offsetBy: 2), close.lowerBound)
                    out.append(MathTypesetter.render(tex, size: font.pointSize + 1, color: color))
                    i = close.upperBound
                    continue
                }
            }
            // Inline-Mathe (`$…$` und `$$…$$` im Fließtext — sonst bleiben
            // sichtbare Dollar-Reste um die Formel stehen).
            if c == "$" {
                let afterFirst = s.index(after: i)
                if afterFirst < s.endIndex, s[afterFirst] == "$",
                   let close = s.range(of: "$$", range: s.index(after: afterFirst)..<s.endIndex) {
                    let tex = slice(s.index(after: afterFirst), close.lowerBound)
                    out.append(MathTypesetter.render(tex, size: font.pointSize + 1, color: color))
                    i = close.upperBound
                    continue
                }
                if let close = s.range(of: "$", range: afterFirst..<s.endIndex),
                   close.lowerBound > afterFirst {
                    let tex = slice(afterFirst, close.lowerBound)
                    out.append(MathTypesetter.render(tex, size: font.pointSize + 1, color: color))
                    i = close.upperBound
                    continue
                }
            }
            out.append(NSAttributedString(string: String(c), attributes: [
                .font: font, .foregroundColor: color
            ]))
            i = s.index(after: i)
        }
        // V228 (#5g): Inline-Mathe (Brüche/Wurzeln) braucht Zeilenhöhe.
        MathTypesetter.adaptLineHeights(out)
        return out
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    // MARK: - Layout

    private func layoutBlocks(width: CGFloat) {
        lastWidth = width
        var y: CGFloat = 0
        for (v, spacing) in blocks {
            if v.superview !== self {
                v.isHidden = selectionOverlayVisible
                addSubview(v)
            }
            if selectionOverlayVisible { bringSubviewToFront(selectionTextView) }
            var h: CGFloat = 1
            if let table = v as? MarkdownTableView {
                h = max(1, table.layoutCells(width: width))
            } else if let inner = v.subviews.first {
                // Wrap mit Padding (Padding im Tag des Wrappers).
                let pad = CGFloat(v.tag) / 100.0
                let innerW = max(20, width - pad * 2)
                var sz: CGSize
                if let label = inner as? UITextView {
                    sz = label.sizeThatFits(CGSize(width: innerW, height: .greatestFiniteMagnitude))
                } else if let stack = inner as? UIStackView {
                    var total: CGFloat = 0
                    for case let row as UITextView in stack.arrangedSubviews {
                        total += ceil(row.sizeThatFits(
                            CGSize(width: innerW, height: .greatestFiniteMagnitude)).height)
                            + stack.spacing
                    }
                    sz = CGSize(width: innerW, height: max(1, total - stack.spacing))
                } else {
                    sz = inner.sizeThatFits(CGSize(width: innerW, height: .greatestFiniteMagnitude))
                }
                let innerH = max(1, ceil(sz.height))
                h = innerH + pad * 2
                inner.frame = CGRect(x: pad, y: pad, width: innerW, height: innerH)
            }
            v.frame = CGRect(x: 0, y: y, width: width, height: h)
            y += h + spacing
        }
        propagateLinkHandler()
        laidOutHeight = max(1, y)
    }
}

private extension UIFont {
    func bold() -> UIFont {
        var f = self
        if let d = withTraits(.traitBold) { f = d }
        return f
    }
    func italic() -> UIFont {
        var f = self
        if let d = withTraits(.traitItalic) { f = d }
        return f
    }
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont? {
        guard let d = fontDescriptor.withSymbolicTraits(traits) else { return nil }
        return UIFont(descriptor: d, size: pointSize)
    }
}
