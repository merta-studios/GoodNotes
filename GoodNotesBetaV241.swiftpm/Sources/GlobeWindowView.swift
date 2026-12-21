import UIKit
import WebKit
import PhotosUI

// V206 (#10): Weltkugel-Fenster. DESIGN APP-FREMD — bewusst KEIN GoodNotes-Look:
// leeres dunkelgraues, quadratisches/eckiges Fenster (KEIN cornerRadius), sehr leichter
// transparent-weißer Rand, ganz leichter kurzer Schatten. Kein Liquid Glass am ✕.
// Z-Index: über ALLES. Harte Ausnahme: die Lasso-Bar und die Apple-Pencil-Squeeze-Bar
// dürfen darüber liegen (sie leben in NotebookView — dokumentierte Ausnahme).
/// V222 (#4d): Kleine Pfeil-Chips brauchen eine GROSSZÜGIGE Trefferfläche —
/// sichtbar klein („kleiner und weiter nach oben"), aber „dennoch gut zu treffen".
final class GlobePaddedHitButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -10, dy: -10).contains(point)
    }
}

final class GlobeWindowView: UIView, UIGestureRecognizerDelegate, UITextFieldDelegate,
    UITextViewDelegate, PHPickerViewControllerDelegate, WKNavigationDelegate,
    UIContextMenuInteractionDelegate {

    static let defaultSize = CGSize(width: 360, height: 300)
    private static let minSize = CGSize(width: 220, height: 170)

    private let contentArea = UIView()
    /// V210 (#5): Raster-Auswahl im Fenster — quadratische Buttons ohne Icon, Titel
    /// UNTEN am Button, grau, KEINE Abrundung, heller beim Hovern, noch heller beim
    /// Klick. Bei zu kleinem Fenster: Liste mit Scrollen.
    private let gridScroll = UIScrollView()
    private var gridButtons: [GlobeGridButton] = []
    /// V211 (#5): Feld-Tap → überblendete, erstmal LEERE Detail-Seite mit Rück-Button
    /// oben links (Design wie der ✕-Button, KEIN Liquid Glass).
    private let detailView = UIView()
    // V217 (Web): eigener Mini-Browser im Web-Bereich — WKWebView + Adressleiste,
    // die Website ist komplett benutzbar (Login, Cookies, Medien).
    private let browserBackButton = UIButton(type: .system)
    private let browserForwardButton = UIButton(type: .system)
    private let browserAddressField = UITextField()
    private let browserGoButton = UIButton(type: .system)
    private let browserReloadButton = UIButton(type: .system)
    private let browserWebView = WKWebView(frame: .zero, configuration: {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        return cfg
    }())
    private let browserProgress = UIProgressView(progressViewStyle: .bar)
    private var browserProgressObservation: NSKeyValueObservation?
    private let browserStartHTML = """
        <!doctype html><html><head><meta name="viewport"
        content="width=device-width, initial-scale=1"><meta name="color-scheme" content="light dark">
        <style>
        body { background:#f6f7f9; color:#3a3a3c; }
        @media (prefers-color-scheme: dark) { body { background:#1c1c1e; color:#e5e5ea; } }
        </style></head>
        <body style="margin:0;display:flex;align-items:center;justify-content:center;
        height:100vh;font-family:-apple-system,sans-serif">
        <div style="text-align:center;padding:24px">
        <div style="font-size:44px">🌐</div>
        <div style="font-size:17px;font-weight:600;margin-top:10px">Web-Bereich</div>
        <div style="font-size:13px;color:#8a8a8e;margin-top:6px">
        Gib oben eine Adresse ein — die Website ist komplett benutzbar.</div>
        </div></body></html>
        """
    // V213 (#4): YouTube-Block der Detail-Seite — „Füge den Link ein, um das Video zu
    // schauen:" + Textbox + „Abspielen" + eingebetteter Player (WKWebView).
    private let videoPromptLabel = UILabel()
    private let videoLinkField = UITextField()
    private let playButton = UIButton(type: .system)
    private let playerView = WKWebView(frame: .zero, configuration: {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        return cfg
    }())
    // V215 (#3): KI-Assistent-Chat-Seite — TextBox wie die YouTube-Box unten, wächst
    // mit den Zeilen (max. halbe Fensterhöhe, darüber Scrollen in der Box), rechts ein
    // quadratischer Absenden-Button (ohne Funktion), Placeholder „Welche Frage hast du?"
    // mittig, links ein Plus-Button → Foto-Galerie (max. 3 Bilder als Vorschau-Felder
    // ÜBER der Box, kleines ✕ zum Löschen), oben links unter „Zurück" ein Menü-Button
    // (ohne Funktion).
    // V216 (G3): Plus/Menü/Textbox/Absenden EXAKT im Design der Zurück-/Kreuz-/Resize-
    // Buttons (klar, eckig, dünner weißer Rand) — nur der Absenden bleibt GRÜN; zentral
    // „Wie kann ich dir helfen?"; KEIN Platzhalter in der Box; Absenden links neben dem
    // Resize-Greifer; Menü öffnet links die „Chats:"-Seitenleiste (Zurück schließt sie).
    private let chatMenuButton = UIButton(type: .system)
    /// V238 (#1): Auswahl über den GANZEN Verlauf (Nachrichten-Grenzen
    /// überschreiten). Native UIKit-Auswahl kann View-Grenzen nie
    /// überschreiten (jede Nachricht ist eine eigene TextView) — deshalb
    /// ein eigener Multi-View-Auswahl-Controller: Halten (0,4 s) + Ziehen
    /// markiert in allen involvierten Nachrichten gleichzeitig, danach
    /// erscheint unten eine dezente Kopier-Leiste (statt „Fertig“ oben).
    private var isCrossChatSelectionActive = false
    private var isApplyingCrossSelection = false
    private var crossSelectionStartOffset = 0
    private var crossSelectionEndOffset = 0
    private var crossSelectionCopiedText = ""
    private var crossSelectionLastPoint: CGPoint = .zero
    private var crossAutoScrollTimer: Timer?
    /// V240 (#2): Kein Kopier-Toast mehr (Nutzer-Vorgabe: „WEG DAMIT“) —
    /// das Loslassen kopiert still; die stehende Markierung ist Feedback.
    /// V239 (#1): Während der Verlauf-Auswahl deaktivierte native Gesten
    /// (TextView-Lupe/Pan + Scroll-Pan) — danach wieder aktiviert.
    private var crossDisabledRecognizers: [UIGestureRecognizer] = []
    private var crossChatSelectionGesture: UILongPressGestureRecognizer?
    private var crossClearTapGesture: UITapGestureRecognizer?
    private var chatImageViewerView: UIView?
    private weak var chatImageViewerSourceView: UIImageView?
    /// V235 (#1): Dezente Haptik an den zentralen Stellen (Kacheln, Sidebar,
    /// Menü, Senden) — wie auf den übrigen Seiten der App.
    /// V240 (#1): Canvas-Feedback (iOS 17.5+) als EINZIGER Haptik-Kanal im
    /// Globe-Fenster — view-gebunden am Fenster, Punkte in Fenster-
    /// Koordinaten. Die view-basierten Standard-Generatoren (V239) liefen
    /// auf dem iPad ins Leere (keine Taptic Engine; ohne Punkt kein
    /// Pencil-Routing) — komplett entfernt.
    private lazy var globeCanvasFeedback: UIFeedbackGenerator? = {
        if #available(iOS 17.5, *) {
            return UICanvasFeedbackGenerator(view: self)
        }
        return nil
    }()
    /// Letzter Pencil-Kontakt (vom passiven Beobachter-Recognizer) — die
    /// Handler-Haptiken feuern nur im frischen Pencil-Kontext (≈1,5 s),
    /// weil Canvas-Feedback nur mit Pencil-Kontakt im Pencil buzzed.
    private var globeLastPencilPoint: CGPoint = .zero
    private var globeLastPencilAt: TimeInterval = -10
    private let chatPlusButton = UIButton(type: .system)
    private let chatInputTextView = UITextView()
    private let chatHelpLabel = UILabel()
    private let chatSendButton = UIButton(type: .system)
    private let chatAttachmentsBar = UIView()
    private let chatSidebarView = UIView()
    private var chatSidebarVisible = false
    /// V219 (#5): ✕ in der Seitenleiste (garantierter Close-Weg).
    private let chatSidebarCloseButton = UIButton(type: .system)
    // V229 (#4): Vollständiges Chat-System in der Seitenleiste — alles eckig.
    // ⬆ „Neuer Chat" (Plus), Trennlinie, „Ältere Chats", Scroll-Frame mit den
    // gespeicherten Verläufen, ⬇ fixierter Einstellungen-Knopf (außerhalb des
    // Scroll-Bereichs, der Scroll-Frame wird an ihn geklippt).
    private let chatSidebarNewButton = UIButton(type: .system)
    private let chatSidebarDivider = UIView()
    private let chatSidebarSectionTitle = UILabel()
    private let chatSidebarScroll = UIScrollView()
    private let chatSidebarSettingsButton = UIButton(type: .system)
    /// Angezeigte Chat-Zeilen (parallel zu `AIChatStore.chats`).
    private var chatSidebarRows: [UIButton] = []
    /// Aktuell geladener Chat (persistiert im `AIChatStore`).
    private var activeChatID: UUID?
    // V218 (#9): Sidebar-Dim (rechts abgedunkelt + nicht benutzbar, nur Resize + ✕).
    private let chatSidebarDim = UIView()
    // V218 (#9): Web — Link-Zeile ausblendbar (Pfeil hoch) + Pfeil runter mittig oben.
    private var browserBarHidden = false
    private let browserHideBarButton = UIButton(type: .system)
    private let browserShowBarButton = GlobePaddedHitButton(type: .system)
    private static let browserLastURLKey = "goodnotes.globe.lastBrowserURL"
    private var chatChipViews: [UIImageView] = []
    private var chatChipCloseButtons: [UIButton] = []
    private var chatAttachments: [UIImage] = []
    private var chatInputH: CGFloat = 30
    // V224 (#7): KI-Chat-System — Verlauf (Dokument-Stil, älteste Nachricht oben),
    // Sync-Status, Rate-Limit-Anzeige (Min-Countdown + Tages-Balken), Typewriter.
    private let chatSyncLabel = UILabel()
    private let chatHistoryScroll = UIScrollView()
    /// V226: Tupel mit Bild-Ansichten (#7f) und gerendertem Markdown (#7e).
    /// V227 (#8): Nachrichten sind nicht-editierbare TextViews (Apple-Text-
    /// markierung + Kopieren im ganzen Verlauf, blauer Cursor/Tint).
    private var chatMessageViews: [(container: UIView, label: UITextView?, role: String,
                                    images: [UIImageView], markdown: MarkdownMessageView?)] = []
    // V234 (#3d): KEINE Gesamt-Transkript-TextView mehr (V231–V233). Die
    // Textmarkierung bleibt immer in der Nachricht selbst (In-Place-Auswahl
    // wie in anderen KI-Apps): eigene Nachrichten verschwinden nicht, und der
    // Verlauf wird nicht zu einem einzigen Textbrei zusammengepresst.
    /// V231 (#5c): Höhen-Cache für `layoutChatMessages` (Resize-Ruckeln):
    /// gemessene Inhaltshöhen je Container, Schlüssel = gerundete Breite.
    private var chatMeasuredHeights: [ObjectIdentifier: (width: CGFloat, size: CGSize)] = [:]
    /// V234 (#3a): Resize-Geste läuft — währenddessen nur billiges Frame-
    /// Layout (s. `handleResizePan` / Gates in `layoutChatMessages` +
    /// `MarkdownMessageView.layoutSubviews`); das volle Inhalts-Relayout
    /// (Markdown-Blocks messen, WebView) läuft erst am Gestenende/
    /// Reopen — das beseitigt das Resize-Ruckeln bei langen Verläufen.
    private var isResizing = false
    // V231 (#5b): Sidebar-Buttons — Hover (rosa) / Gedrückt (grau) animiert.
    private var chatSidebarHoverButton: UIButton?
    private var chatSidebarPressedButton: UIButton?
    private var chatSidebarBaseWhite: [UIButton: (white: CGFloat, alpha: CGFloat)] = [:]
    var chatHistory: [AIChatMessage] = []
    private var chatTypewriterTimer: Timer?
    private var chatTypewriterFullText = ""
    private var chatTypewriterIndex = 0
    private weak var chatTypewriterLabel: UITextView?
    /// V227 (#8): Nur die KI-Chat-Detailseite darf Chat-Chrome (Senden-Knopf,
    /// Limit-Balken/-Label) zeigen — sonst lecken sie in Web/YouTube sichtbar.
    private var isChatDetailActive = false
    private let chatRateLabel = UILabel()
    private let chatDailyBarBack = UIView()
    private let chatDailyBarFill = UIView()
    private let chatDailyLabel = UILabel()
    private var chatDayFraction: CGFloat = 1
    private var chatCountdownTimer: Timer?
    private var chatSendInFlight = false
    // V225 (#6c): Fehler-Overlay — NUR Text im roten halbtransparenten Frame, mittig
    // über das gesamte Fenster gelegt (wenig Abstand, stärkerer Rand).
    private let chatErrorOverlay = UIView()
    private let chatErrorLabel = UILabel()
    private let chatErrorIcon = UIImageView()
    // V225 (#6i): Generierung — 3 animierte Punkte an der KI-Position + daneben
    // überblendender Status-Text („Verbindung zum Server wird hergestellt" /
    // „Antwort wird generiert").
    private let chatTypingView = UIView()
    private let chatTypingDots = UIView()
    private let chatTypingStatusLabel = UILabel()
    private var chatTypingDotTimer: Timer?
    private var chatTypingPhaseTimer: Timer?
    private var chatTypingDotIndex = 0
    /// V224 (#7): „Senden ohne Anbieter/Key → KI-Anbieter-Einstellungen öffnen".
    var onOpenAISettings: (() -> Void)?
    private let backButton = UIButton(type: .system)
    private var detailVisible = false
    private let closeButton = UIButton(type: .system)
    private let resizeGrabber = UIView()
    private let grabberGlyph = UIImageView()

    var onClose: (() -> Void)?

    // V221 (#6): YouTube-Einklappung — „Pfeil-nach-oben mittig über Video" (Klick →
    // Ränder direkt ans Video, oben eingeklappt mit Pfeil-nach-unten) + Zustände für
    // die Wiederherstellung und die Z-Ordnungs-Garantie (Lasso-Bar IMMER oben).
    private let videoCollapseButton = UIButton(type: .system)
    private let videoExpandButton = GlobePaddedHitButton(type: .system)
    private var videoCollapsed = false
    private var preVideoCollapseFrame: CGRect = .zero
    /// V221 (#6): „Lasso-Bar IMMER über dem Fenster" — der Host (NotebookView) heilt
    /// nach JEDEM Layout des Fensters die Z-Ordnung (Lasso-Bar/Squeeze-Bar darüber).
    var onEnsureZOrder: (() -> Void)?

    private var initialFrame: CGRect = .zero
    private var panStartFrame: CGRect = .zero
    private var dragStartLocation: CGPoint = .zero
    private var resizeStartFrame: CGRect = .zero

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)

        // Design app-fremd: dunkelgrau, eckig, dünner weißer Rand, kurzer Schatten.
        backgroundColor = UIColor(white: 0.17, alpha: 1)
        layer.cornerRadius = 0
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)

        // V210 (#5): Inhalt = Raster-Auswahl (KI-Assistent, YouTube, Web, Ansicht).
        // V227 (#8): Inhalt wird am Fensterrand geklippt — die Chat-Seitenleiste
        // rutscht beim Ein-/Ausblenden nicht mehr links ÜBER den Rand.
        contentArea.backgroundColor = .clear
        contentArea.clipsToBounds = true
        addSubview(contentArea)
        gridScroll.backgroundColor = .clear
        gridScroll.alwaysBounceVertical = false
        // V235 (#1): Kein Touch-Verzögern — Taps/Long-Presss greifen sofort.
        gridScroll.delaysContentTouches = false
        gridScroll.showsVerticalScrollIndicator = true
        contentArea.addSubview(gridScroll)
        for (title, iconName) in [("KI-Assistent", "G44KiAssistentFarbe"),
                                 ("YouTube", "B03YoutubeFarbe"),
                                 ("Web", "B03WebMiniBrowserFarbe"),
                                 ("Ansicht", "B03InhaltAnzeigenFarbe")] {
            let btn = GlobeGridButton(title: title, iconName: iconName)
            btn.onTap = { [weak self, weak btn] in
                guard let self, let btn else { return }
                self.showDetail(title: btn.titleText)
            }
            gridScroll.addSubview(btn)
            gridButtons.append(btn)
        }
        // V211 (#5): Detail-Seite (leer) + Rück-Button oben links (wie der ✕-Button).
        detailView.backgroundColor = .clear
        detailView.clipsToBounds = true
        detailView.alpha = 0
        detailView.isHidden = true
        contentArea.addSubview(detailView)
        backButton.setTitle("‹", for: .normal)
        backButton.titleLabel?.font = UIFont.systemFont(ofSize: 22, weight: .semibold)
        backButton.setTitleColor(UIColor.white.withAlphaComponent(0.85), for: .normal)
        backButton.setTitleColor(.white, for: .highlighted)
        backButton.backgroundColor = .clear
        backButton.layer.cornerRadius = 0
        backButton.layer.borderWidth = 1
        backButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        detailView.addSubview(backButton)

        // V213 (#4): YouTube-Kram — Optik im dunklen, eckigen Weltkugel-Stil.
        videoPromptLabel.text = "Füge den Link ein, um das Video zu schauen:"
        videoPromptLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        videoPromptLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        videoPromptLabel.numberOfLines = 2
        videoPromptLabel.textAlignment = .center
        videoPromptLabel.isHidden = true
        detailView.addSubview(videoPromptLabel)

        videoLinkField.placeholder = "https://www.youtube.com/watch?v=..."
        videoLinkField.font = UIFont.systemFont(ofSize: 13)
        // V215 (#3): „Text links und rechts mehr Abstand … von der Höhe her mittig".
        videoLinkField.contentVerticalAlignment = .center
        let fieldPad = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        videoLinkField.leftView = fieldPad
        videoLinkField.leftViewMode = .always
        let fieldPadR = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        videoLinkField.rightView = fieldPadR
        videoLinkField.rightViewMode = .always
        videoLinkField.textColor = .white
        videoLinkField.backgroundColor = UIColor.white.withAlphaComponent(0.07)
        videoLinkField.layer.borderWidth = 1
        videoLinkField.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        videoLinkField.keyboardType = .URL
        videoLinkField.autocapitalizationType = .none
        videoLinkField.autocorrectionType = .no
        videoLinkField.returnKeyType = .done
        videoLinkField.delegate = self
        videoLinkField.isHidden = true
        detailView.addSubview(videoLinkField)

        playButton.setTitle("Abspielen", for: .normal)
        playButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        playButton.setTitleColor(UIColor.white.withAlphaComponent(0.9), for: .normal)
        playButton.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        playButton.layer.borderWidth = 1
        playButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        playButton.isHidden = true
        detailView.addSubview(playButton)

        playerView.backgroundColor = .black
        playerView.isOpaque = false
        playerView.scrollView.isScrollEnabled = false
        playerView.isHidden = true
        detailView.addSubview(playerView)

        // V217 (Web): Mini-Browser — Buttons im App-Design (klar, eckig, weißer Rand).
        for btn in [browserBackButton, browserForwardButton, browserGoButton, browserReloadButton] {
            btn.backgroundColor = .clear
            btn.layer.cornerRadius = 0
            btn.layer.borderWidth = 1
            btn.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
            btn.tintColor = UIColor.white.withAlphaComponent(0.85)
            btn.isHidden = true
            detailView.addSubview(btn)
        }
        browserBackButton.setImage(UIImage(systemName: "chevron.left",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)), for: .normal)
        browserForwardButton.setImage(UIImage(systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)), for: .normal)
        // V218 (#9): „Go-Button weg → stattdessen Pfeil-nach-oben (blendet Link-Zeile
        // aus, mehr Platz) + Pfeil-nach-unten-Button mittig oben zum Einblenden."
        browserHideBarButton.setImage(UIImage(systemName: "chevron.up",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)),
            for: .normal)
        browserHideBarButton.tintColor = UIColor.white.withAlphaComponent(0.75)
        browserHideBarButton.backgroundColor = .clear
        browserHideBarButton.layer.borderWidth = 1
        browserHideBarButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        browserHideBarButton.addTarget(self, action: #selector(browserHideBarTapped), for: .touchUpInside)
        browserHideBarButton.isHidden = true
        detailView.addSubview(browserHideBarButton)

        // V219 (#5): „Pfeil-nach-unten nicht gut sichtbar" — größerer Pfeil, hellerer
        // Rand + deutlicheres Glyph (vorher 11pt/0,75/0,22 fast unsichtbar).
        browserShowBarButton.setImage(UIImage(systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)),
            for: .normal)
        browserShowBarButton.tintColor = UIColor.white.withAlphaComponent(0.95)
        browserShowBarButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        browserShowBarButton.layer.borderWidth = 1
        browserShowBarButton.layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
        browserShowBarButton.addTarget(self, action: #selector(browserShowBarTapped), for: .touchUpInside)
        browserShowBarButton.isHidden = true
        detailView.addSubview(browserShowBarButton)

        // V221 (#6): YouTube-Einklapp-Chips (Design wie der Pfeil-nach-unten-Chip).
        for (btn, sym, sel) in [(videoCollapseButton, "chevron.up", #selector(videoCollapseTapped)),
                                (videoExpandButton, "chevron.down", #selector(videoExpandTapped))] {
            btn.setImage(UIImage(systemName: sym,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)),
                for: .normal)
            btn.tintColor = UIColor.white.withAlphaComponent(0.95)
            btn.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            btn.layer.borderWidth = 1
            btn.layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
            btn.layer.cornerRadius = 0
            btn.addTarget(self, action: sel, for: .touchUpInside)
            btn.isHidden = true
            detailView.addSubview(btn)
        }

        browserGoButton.setImage(UIImage(systemName: "arrow.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)), for: .normal)
        browserReloadButton.setImage(UIImage(systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)), for: .normal)
        browserBackButton.alpha = 0.45
        browserForwardButton.alpha = 0.45
        browserBackButton.addTarget(self, action: #selector(browserBackTapped), for: .touchUpInside)
        browserForwardButton.addTarget(self, action: #selector(browserForwardTapped), for: .touchUpInside)
        browserGoButton.addTarget(self, action: #selector(browserGoTapped), for: .touchUpInside)
        browserReloadButton.addTarget(self, action: #selector(browserReloadTapped), for: .touchUpInside)

        browserAddressField.backgroundColor = .clear
        browserAddressField.layer.cornerRadius = 0
        browserAddressField.layer.borderWidth = 1
        browserAddressField.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        browserAddressField.font = UIFont.systemFont(ofSize: 13)
        browserAddressField.textColor = .white
        browserAddressField.keyboardType = .URL
        browserAddressField.autocapitalizationType = .none
        browserAddressField.autocorrectionType = .no
        browserAddressField.returnKeyType = .go
        browserAddressField.clearButtonMode = .whileEditing
        browserAddressField.attributedPlaceholder = NSAttributedString(
            string: "Adresse eingeben …",
            attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.45)])
        browserAddressField.leftViewMode = .always
        let lockWrap = UIView(frame: CGRect(x: 0, y: 0, width: 28, height: 30))
        let lockIcon = UIImageView(image: UIImage(systemName: "globe"))
        lockIcon.tintColor = UIColor.white.withAlphaComponent(0.55)
        lockIcon.frame = CGRect(x: 8, y: 7, width: 16, height: 16)
        lockIcon.isUserInteractionEnabled = false
        lockWrap.addSubview(lockIcon)
        browserAddressField.leftView = lockWrap
        browserAddressField.delegate = self
        browserAddressField.isHidden = true
        detailView.addSubview(browserAddressField)

        browserProgress.progressTintColor = AppTheme.penSelection
        browserProgress.trackTintColor = UIColor.white.withAlphaComponent(0.12)
        browserProgress.isHidden = true
        detailView.addSubview(browserProgress)

        browserWebView.navigationDelegate = self
        browserWebView.allowsBackForwardNavigationGestures = true
        browserWebView.backgroundColor = .clear
        browserWebView.isOpaque = false
        browserWebView.underPageBackgroundColor = .clear
        // V221 (#6): „externe Links im hiesigen Browser halten" — target=_blank/window.open
        // wird hier abgefangen (siehe `webView(_:createWebViewFor:...)`) und IMMER im
        // eigenen Mini-Browser geladen.
        // V221 (#6): „Websites an Dark/Hell-Mode anpassen" — `color-scheme` sorgt dafür,
        // dass Formulare/Scrollbars/`prefers-color-scheme`-Seiten dem System-Modus folgen.
        let schemeScript = WKUserScript(source: """
            (function() {
              var m = document.createElement('meta');
              m.name = 'color-scheme'; m.content = 'light dark';
              (document.head || document.documentElement).appendChild(m);
              var s = document.createElement('style');
              s.textContent = ':root { color-scheme: light dark; }';
              (document.head || document.documentElement).appendChild(s);
            })();
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        browserWebView.configuration.userContentController.addUserScript(schemeScript)
        browserWebView.isHidden = true
        detailView.addSubview(browserWebView)
        browserProgressObservation = browserWebView.observe(\.estimatedProgress) { [weak self] web, _ in
            guard let self, !self.browserWebView.isHidden else { return }
            self.browserProgress.progress = Float(web.estimatedProgress)
            self.browserProgress.isHidden = web.estimatedProgress >= 1.0
        }

        // V216 (G3): KI-Chat-Bausteine — Design EXAKT wie Zurück/Kreuz/Resize
        // (klar, eckig, 1-pt-Rand weiß 0,22); nur „Absenden" bleibt grün.
        // V219 (#5): „Menü Knopf WEG … quadratischer Knopf mit 3 Strichen, KEIN Text" —
        // quadratischer Hamburger-Knopf EXAKT im Zurück-/Kreuz-Design.
        chatMenuButton.setTitle(nil, for: .normal)
        chatMenuButton.setImage(UIImage(systemName: "line.3.horizontal",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
            for: .normal)
        chatMenuButton.tintColor = UIColor.white.withAlphaComponent(0.85)
        chatMenuButton.backgroundColor = .clear
        chatMenuButton.layer.cornerRadius = 0
        chatMenuButton.layer.borderWidth = 1
        chatMenuButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        chatMenuButton.addTarget(self, action: #selector(chatMenuTapped), for: .touchUpInside)
        detailView.addSubview(chatMenuButton)
        // V240 (#2): Weder Leiste noch Toast — Loslassen kopiert still.
        // V219 (#5): ✕ in der Seitenleiste selbst (vierter, GARANTIERter Close-Weg).
        chatSidebarCloseButton.setTitle("✕", for: .normal)
        chatSidebarCloseButton.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        chatSidebarCloseButton.setTitleColor(UIColor.white.withAlphaComponent(0.85), for: .normal)
        chatSidebarCloseButton.backgroundColor = .clear
        chatSidebarCloseButton.layer.borderWidth = 1
        chatSidebarCloseButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        chatSidebarCloseButton.addTarget(self, action: #selector(chatSidebarCloseTapped), for: .touchUpInside)
        // V231 (#5b): Auch der Sidebar-Schließen-Knopf mit Hover/Klick-Animation
        // (Basis transparent — Hover füllt rosa, Gedrückt grau).
        decorateSidebarButton(chatSidebarCloseButton, baseWhite: 1, baseAlpha: 0)
        chatSidebarView.addSubview(chatSidebarCloseButton)

        // V218 (#9): Dim rechts neben der Sidebar + Tap = schließen.
        chatSidebarDim.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        chatSidebarDim.isHidden = true
        // V228 (#5a): Anfangszustand = komplett ausgeblendet/verschoben. Vorher
        // standen Alpha/Transform auf „sichtbar" — die erste Einblend-Animation
        // startete vom sichtbaren Zustand und lief gar nicht (die Sidebar
        // poppte einfach da). Jetzt fährt sie auch beim allerersten Öffnen
        // weich von links ein.
        chatSidebarDim.alpha = 0
        chatSidebarDim.isUserInteractionEnabled = false
        chatSidebarDim.addGestureRecognizer(UITapGestureRecognizer(
            target: self, action: #selector(chatSidebarDimTapped)))
        detailView.addSubview(chatSidebarDim)

        chatPlusButton.setImage(UIImage(systemName: "plus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
            for: .normal)
        chatPlusButton.tintColor = UIColor.white.withAlphaComponent(0.85)
        chatPlusButton.backgroundColor = .clear
        chatPlusButton.layer.cornerRadius = 0
        chatPlusButton.layer.borderWidth = 1
        chatPlusButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        chatPlusButton.addTarget(self, action: #selector(chatPlusTapped), for: .touchUpInside)
        detailView.addSubview(chatPlusButton)

        chatInputTextView.backgroundColor = .clear
        chatInputTextView.layer.cornerRadius = 0
        chatInputTextView.layer.borderWidth = 1
        chatInputTextView.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        chatInputTextView.font = UIFont.systemFont(ofSize: 13)
        chatInputTextView.textColor = .white
        chatInputTextView.keyboardAppearance = .dark
        chatInputTextView.textContainerInset = UIEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)
        chatInputTextView.textContainer.lineFragmentPadding = 4
        chatInputTextView.delegate = self
        chatInputTextView.isScrollEnabled = false
        detailView.addSubview(chatInputTextView)

        chatHelpLabel.text = "Wie kann ich dir helfen?"
        chatHelpLabel.font = AppTheme.futuraDemi(17)
        chatHelpLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        chatHelpLabel.textAlignment = .center
        detailView.addSubview(chatHelpLabel)

        chatSendButton.setImage(UIImage(systemName: "arrow.up",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)),
            for: .normal)
        chatSendButton.tintColor = .white
        chatSendButton.backgroundColor = AppTheme.penSelection
        chatSendButton.layer.cornerRadius = 0
        chatSendButton.layer.borderWidth = 1
        chatSendButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        // V224 (#7b): „Senden-Button erst, wenn mindestens 1 Zeichen im Textfeld" +
        // V224 (#7): echte Senden-Aktion.
        chatSendButton.addTarget(self, action: #selector(chatSendTapped), for: .touchUpInside)
        // V225 (#6f): „Send-Button immer sichtbar, nicht klickbar = grau/abgedunkelt".
        chatSendButton.isHidden = false
        detailView.addSubview(chatSendButton)

        // V224 (#7): Sync-Status oben im Chat. V225 (#6d): „Sync-Label oben rechts WEG"
        // — bleibt komplett unsichtbar.
        chatSyncLabel.font = AppTheme.futuraMedium(11.5)
        chatSyncLabel.textColor = UIColor.white.withAlphaComponent(0.55)
        chatSyncLabel.textAlignment = .right
        chatSyncLabel.text = "nicht synchronisiert"
        chatSyncLabel.isHidden = true
        detailView.addSubview(chatSyncLabel)

        // V224 (#7c): scrollbarer Verlauf — älteste Nachricht OBEN, neue darunter.
        chatHistoryScroll.backgroundColor = .clear
        chatHistoryScroll.alwaysBounceVertical = true
        // V235 (#1): Kein Touch-Verzögern — Long-Press (Gesamt-Auswahl) greift sofort.
        // V236 (#1): Standard (true) — der ScrollView wartet, bis sein Pan
        // scheitert, und gibt der nativen Textauswahl Vorrang. V235s `false`
        // ließ den Pan jede Markierungs-Geste stehlen („keine Markierung").
        chatHistoryScroll.delaysContentTouches = true
        chatHistoryScroll.showsVerticalScrollIndicator = true
        detailView.addSubview(chatHistoryScroll)

        // V224 (#7f/7g): „Du kannst wieder schreiben in: X" + Tageslimit-Balken.
        chatRateLabel.font = AppTheme.futuraDemi(13)
        chatRateLabel.textColor = UIColor.systemOrange
        chatRateLabel.textAlignment = .center
        chatRateLabel.isHidden = true
        detailView.addSubview(chatRateLabel)
        chatDailyBarBack.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        chatDailyBarBack.layer.cornerRadius = 3
        detailView.addSubview(chatDailyBarBack)
        chatDailyBarFill.backgroundColor = UIColor.systemGreen
        chatDailyBarFill.layer.cornerRadius = 3
        chatDailyBarBack.addSubview(chatDailyBarFill)
        chatDailyLabel.font = AppTheme.futuraMedium(11.5)
        chatDailyLabel.textColor = UIColor.white.withAlphaComponent(0.55)
        // V225 (#6h): „Nutzungslimits: X % übrig" linksbündig.
        chatDailyLabel.textAlignment = .left
        chatDailyLabel.text = "Nutzungslimits: 100 % übrig"
        detailView.addSubview(chatDailyLabel)

        // V225 (#6c): roter halbtransparenter Fehler-Frame mittig über dem GESAMTEN
        // Fenster (wenig Abstand, stärkerer Rand), NUR Text + eigenes SF-Symbol (6j).
        chatErrorOverlay.backgroundColor = UIColor.systemRed.withAlphaComponent(0.22)
        chatErrorOverlay.layer.borderWidth = 2
        chatErrorOverlay.layer.borderColor = UIColor.systemRed.withAlphaComponent(0.85).cgColor
        chatErrorOverlay.layer.cornerRadius = 12
        chatErrorOverlay.layer.cornerCurve = .continuous
        chatErrorOverlay.isHidden = true
        chatErrorOverlay.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(chatErrorTapped)))
        detailView.addSubview(chatErrorOverlay)
        chatErrorIcon.image = UIImage(systemName: "exclamationmark.triangle.fill")?
            .withTintColor(.systemRed, renderingMode: .alwaysOriginal)
        chatErrorIcon.contentMode = .scaleAspectFit
        chatErrorIcon.isUserInteractionEnabled = false
        chatErrorOverlay.addSubview(chatErrorIcon)
        chatErrorLabel.font = AppTheme.futuraMedium(13)
        chatErrorLabel.textColor = .white
        chatErrorLabel.numberOfLines = 0
        chatErrorLabel.isUserInteractionEnabled = false
        chatErrorOverlay.addSubview(chatErrorLabel)

        // V225 (#6i): 3 animierte Punkte + überblendender Status-Text an der KI-Position.
        chatTypingView.isHidden = true
        chatTypingView.isUserInteractionEnabled = false
        chatHistoryScroll.addSubview(chatTypingView)
        chatTypingDots.isUserInteractionEnabled = false
        chatTypingView.addSubview(chatTypingDots)
        for i in 0..<3 {
            let dot = UIView()
            dot.backgroundColor = UIColor.white.withAlphaComponent(0.55)
            dot.layer.cornerRadius = 2.5
            dot.frame = CGRect(x: CGFloat(i) * 10, y: 0, width: 5, height: 5)
            chatTypingDots.addSubview(dot)
        }
        chatTypingStatusLabel.font = AppTheme.futuraMedium(11.5)
        chatTypingStatusLabel.textColor = UIColor.white.withAlphaComponent(0.62)
        chatTypingStatusLabel.text = "Verbindung zum Server wird hergestellt"
        chatTypingView.addSubview(chatTypingStatusLabel)

        NotificationCenter.default.addObserver(
            self, selector: #selector(chatServiceStateChanged),
            name: AIChatService.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(chatTextsChanged),
            name: UITextView.textDidChangeNotification, object: nil)

        chatAttachmentsBar.isHidden = true
        detailView.addSubview(chatAttachmentsBar)

        // V216 (G3): „Chats:"-Seitenleiste (hellerer Bereich von links, erstmal leer).
        // V223 (#8): „Chat Seitenleiste NICHT transparent, muss ÜBER allem liegen,
        // nicht dahinter" — opake Fläche (kein Durchschimmer-Alpha), in `layoutSubviews`
        // garantiert über dem Chat-Inhalt.
        chatSidebarView.backgroundColor = UIColor(white: 0.115, alpha: 1)
        chatSidebarView.layer.borderWidth = 1
        chatSidebarView.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        chatSidebarView.isHidden = true
        // V228 (#5a): wie beim Dim — der „versteckt"-Endzustand (Alpha 0 +
        // nach links verschoben + keine Interaktion) wird einmalig beim
        // Erzeugen gesetzt, damit die ERSTE Einblend-Animation wirklich
        // animiert statt zu poppen.
        chatSidebarView.alpha = 0
        chatSidebarView.transform = CGAffineTransform(translationX: -28, y: 0)
        chatSidebarView.isUserInteractionEnabled = false
        detailView.addSubview(chatSidebarView)
        // V229 (#4): Vollständiges Chat-System — ALLE Elemente eckig (kein
        // Radius), Felder etwas heller als das Sidebar-Grau; beim Hovern/
        // Drücken noch grauer. Oben „Neuer Chat" (Plus), Trennlinie, Titel
        // „Ältere Chats", Scroll-Frame mit den gespeicherten Verläufen
        // (`AIChatStore`), unten fixiert der Einstellungen-Knopf.
        func sidebarButton(_ btn: UIButton, title: String, symbol: String?) {
            btn.layer.cornerRadius = 0
            btn.backgroundColor = UIColor.white.withAlphaComponent(0.16)
            btn.tintColor = UIColor.white.withAlphaComponent(0.92)
            btn.setTitleColor(UIColor.white.withAlphaComponent(0.92), for: .normal)
            btn.setTitleColor(UIColor.white, for: .highlighted)
            // V231 (#5b): Hover rosa / Gedrückt grau — animiert über
            // `decorateSidebarButton` statt statischem Highlight-Bild.
            // V233 (#2): Basis ist Weiß mit Alpha 0.16 (wie oben gesetzt) —
            // `baseWhite: 0.16` ergab deckendes Dunkelgrau 0.16 (zu dunkel).
            decorateSidebarButton(btn, baseWhite: 1, baseAlpha: 0.16)
            if let symbol {
                btn.setImage(UIImage(systemName: symbol,
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)),
                             for: .normal)
            }
            btn.titleLabel?.font = AppTheme.futuraDemi(14)
            btn.contentHorizontalAlignment = .left
            btn.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
            btn.titleEdgeInsets = UIEdgeInsets(top: 0, left: symbol == nil ? 0 : 8, bottom: 0, right: 0)
        }
        sidebarButton(chatSidebarNewButton, title: "Neuer Chat", symbol: "plus")
        chatSidebarNewButton.setTitle("Neuer Chat", for: .normal)
        chatSidebarNewButton.addTarget(self, action: #selector(chatSidebarNewChatTapped), for: .touchUpInside)
        // V230 (#5): Kopf liegt IM Scroll-Inhalt (siehe Layout unten).
        chatSidebarScroll.addSubview(chatSidebarNewButton)

        chatSidebarDivider.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        chatSidebarScroll.addSubview(chatSidebarDivider)

        chatSidebarSectionTitle.text = "Ältere Chats"
        chatSidebarSectionTitle.font = AppTheme.futuraDemi(13)
        chatSidebarSectionTitle.textColor = UIColor.white.withAlphaComponent(0.55)
        chatSidebarScroll.addSubview(chatSidebarSectionTitle)

        chatSidebarScroll.backgroundColor = .clear
        chatSidebarScroll.alwaysBounceVertical = true
        // V235 (#1): Kein Touch-Verzögern in der Sidebar.
        chatSidebarScroll.delaysContentTouches = false
        chatSidebarScroll.showsVerticalScrollIndicator = true
        chatSidebarView.addSubview(chatSidebarScroll)

        sidebarButton(chatSidebarSettingsButton, title: "Einstellungen", symbol: "gearshape")
        chatSidebarSettingsButton.setTitle("Einstellungen", for: .normal)
        // V230 (#5): NUR Einstellungen trägt unten den fokussierten Zustand
        // (dauerhaft hervorgehoben wie der aktive Chat) — alle anderen
        // Sidebar-Knöpfe bleiben im ruhigen Normalzustand.
        // V231 (#5b): Fokussierte Basis-Helligkeit jetzt über die animierte
        // Schattierung (0.30 statt 0.16) — Hover/Gedrückt bleiben aktiv.
        // V233 (#2): Weiß mit Alpha 0.30 statt deckendem Grau 0.30 (s. o.).
        decorateSidebarButton(chatSidebarSettingsButton, baseWhite: 1, baseAlpha: 0.30)
        chatSidebarSettingsButton.addTarget(self, action: #selector(chatSidebarSettingsTapped), for: .touchUpInside)
        chatSidebarView.addSubview(chatSidebarSettingsButton)

        // ✕ oben rechts — quadratisch, weiß-transparenter Klick-Hintergrund, KEIN Glass.
        closeButton.setTitle("✕", for: .normal)
        closeButton.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        closeButton.setTitleColor(UIColor.white.withAlphaComponent(0.85), for: .normal)
        closeButton.setTitleColor(UIColor.white, for: .highlighted)
        // V221 (#6): „Resizer + ✕ an tatsächliche Hintergrundfarbe anpassen" — beide
        // bekommen die echte Fensterfläche als Chip-Hintergrund, damit sie über JEDEM
        // Website-Inhalt lesbar bleiben (helle Seiten ließen die weißen Glyphen verschwinden).
        closeButton.backgroundColor = UIColor(white: 0.17, alpha: 0.92)
        closeButton.layer.cornerRadius = 0
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        // V219 (#5): „Resize-Griff unten rechts nicht sichtbar" — höherer Kontrast
        // (dezent dunkler Klick-Hintergrund, Rand 0,5, helles Glyph) + wird in
        // `layoutSubviews` garantiert nach vorn geholt.
        // V221 (#6): siehe ✕ — Chip in der tatsächlichen Hintergrundfarbe des Fensters.
        resizeGrabber.backgroundColor = UIColor(white: 0.17, alpha: 0.92)
        resizeGrabber.layer.borderWidth = 1
        resizeGrabber.layer.borderColor = UIColor.white.withAlphaComponent(0.5).cgColor
        addSubview(resizeGrabber)
        grabberGlyph.image = UIImage(systemName: "arrow.down.right.and.arrow.up.left")
        grabberGlyph.tintColor = UIColor.white.withAlphaComponent(0.92)
        grabberGlyph.contentMode = .scaleAspectFit
        grabberGlyph.isUserInteractionEnabled = false
        resizeGrabber.addSubview(grabberGlyph)

        let resizePan = UIPanGestureRecognizer(target: self, action: #selector(handleResizePan(_:)))
        resizeGrabber.addGestureRecognizer(resizePan)

        // V207 (#10d): ECHTER Pan statt Halten+Ziehen — sofort zuverlässig, kein langes
        // Pressen nötig („es soll einfacher und zuverlässiger funktionieren").
        // V208 (#9b): Ziehen NUR über den Teil OBEN LINKS neben dem ✕ („das Fenster kann
        // man überall ziehen, darf man nicht") — nicht mehr über die ganze Fläche.
        let dragPan = UIPanGestureRecognizer(target: self, action: #selector(handleDragPan(_:)))
        dragPan.maximumNumberOfTouches = 1
        // V241 (#1): NIEMALS Touches entziehen (Default wäre true!) — der Pan
        // beginnt sonst bei wanderndem Kontaktpunkt (Pencil Hover→Contact-
        // Sprung) und frisst Kachel-/✕-Taps (Button bleibt hell, nichts
        // passiert, Fenster scheint tot). Drag läuft über die Action weiter.
        dragPan.cancelsTouchesInView = false
        dragPan.delaysTouchesBegan = false
        dragPan.delegate = self
        addGestureRecognizer(dragPan)

        // V238 (#1): Verlauf-weite Auswahl — Halten (0,4 s) + Ziehen über
        // Nachrichtengrenzen hinweg (eigener Controller unten). Bewusst
        // LANGSAMER als die native Auswahl: Wer sofort zieht, nutzt weiter
        // die native In-Nachricht-Markierung; wer hält und dann zieht,
        // bekommt die Auswahl über den ganzen Verlauf.
        let crossSel = UILongPressGestureRecognizer(target: self, action: #selector(handleCrossChatSelection(_:)))
        // V240 (#2): Press-and-Drag muss zuverlässig greifen — 0,28 s Halten
        // (schneller als die native Auswahl ≈0,5 s) + 60 pt Toleranz davor.
        // Vorher: 0,4 s/12 pt → jeder sofortige Zug ließ die Geste scheitern
        // („gar kein Text markierbar“). Nach dem Erkennen besitzt sie den
        // Touch exklusiv (kein Scroll-/Native-Kampf, s. Delegate unten).
        crossSel.minimumPressDuration = 0.28
        crossSel.allowableMovement = 60
        crossSel.cancelsTouchesInView = true
        crossSel.delaysTouchesBegan = false
        crossSel.delegate = self
        chatHistoryScroll.addGestureRecognizer(crossSel)
        crossChatSelectionGesture = crossSel
        // Tippen in den Verlauf beendet die stehende Auswahl wieder
        // (nur aktiv, solange die Kopier-Leiste sichtbar ist).
        let clearTap = UITapGestureRecognizer(target: self, action: #selector(handleCrossSelectionClearTap(_:)))
        clearTap.cancelsTouchesInView = false
        clearTap.delaysTouchesBegan = false
        clearTap.delegate = self
        chatHistoryScroll.addGestureRecognizer(clearTap)
        crossClearTapGesture = clearTap

        // V240 (#1): PASSIVER Pencil-Beobachter statt V238-Press-Feedback —
        // der Recognizer erkennt NIE (bleibt in .possible): keine Skalierung,
        // keine Touch-Interferenz. Er bereitet nur die Canvas-Haptik beim
        // Pencil-Down vor und feuert sie beim Tap-Up auf derselben Kontrolle.
        // („Buttons komisch gemacht“ → komplett rückgängig gemacht.)
        let pressFeedback = GlobePressFeedbackGestureRecognizer()
        pressFeedback.cancelsTouchesInView = false
        pressFeedback.delaysTouchesBegan = false
        pressFeedback.delegate = self
        pressFeedback.onPencilDown = { [weak self] point in
            guard let self else { return }
            globeLastPencilPoint = point
            globeLastPencilAt = CACurrentMediaTime()
            if #available(iOS 17.5, *),
               let gen = globeCanvasFeedback as? UICanvasFeedbackGenerator {
                gen.prepare()
            }
        }
        pressFeedback.onPencilTap = { [weak self] point in
            guard let self else { return }
            globeLastPencilPoint = point
            globeLastPencilAt = CACurrentMediaTime()
            if #available(iOS 17.5, *),
               let gen = globeCanvasFeedback as? UICanvasFeedbackGenerator {
                gen.pathCompleted(at: point)
            }
        }
        addGestureRecognizer(pressFeedback)

        NotificationCenter.default.addObserver(
            self, selector: #selector(clampOnScreen),
            name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    // V221 (#6): „Websites an Dark/Hell-Mode anpassen" — Over-Scroll-/Unterseiten-
    // Flächen folgen dem System-Modus (die Seiten selbst via `color-scheme`-Script).
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let dark = traitCollection.userInterfaceStyle == .dark
        browserWebView.underPageBackgroundColor =
            dark ? UIColor(white: 0.11, alpha: 1) : UIColor(white: 0.96, alpha: 1)
    }

    /// V208 (#9b): Ziehen NICHT überall (Inhalt/Karte/Greifer bleiben frei).
    /// V211 (#5): „man kann es nicht zuverlässig verschieben" — die Zone ist jetzt das
    /// GESAMTE Kopfband links neben dem ✕ (64 pt hoch) PLUS die Randstreifen (16 pt)
    /// links/rechts/unten um den Inhalt herum: großzügig greifbar, ohne dass Karten
    /// oder der Greifer mitziehen.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === crossChatSelectionGesture {
            let pt = gestureRecognizer.location(in: chatHistoryScroll)
            return crossSelectionPointHasText(at: pt)
        }
        if gestureRecognizer === crossClearTapGesture {
            // V239 (#1): Solange eine Auswahl steht, löscht jeder Tap sie.
            guard isCrossChatSelectionActive || !crossSelectionCopiedText.isEmpty else { return false }
            return true
        }
        if gestureRecognizer is UIPanGestureRecognizer, gestureRecognizer.view === self {
            // V212 (#5): „man kann es nicht zuverlässig verschieben" — große Ziehzonen:
            // Kopfband links neben dem ✕ (72 pt) + 24-pt-Randstreifen + generell alles,
            // was KEIN bedienbares Element ist (Buttons/Greifer/Raster bleiben frei).
            // V241 (#1): Zonen am TOUCH-DOWN-Punkt prüfen (location − Translation),
            // nicht an der wandernden Begann-Position — der Pencil-Kontakt
            // springt vom Hover-Punkt weg und ließ Taps sonst in die Drag-Zone
            // rutschen (✕/Kacheln tot, Button blieb hell).
            let locNow = gestureRecognizer.location(in: self)
            let trNow = (gestureRecognizer as? UIPanGestureRecognizer)?.translation(in: self) ?? .zero
            let pt = CGPoint(x: locNow.x - trNow.x, y: locNow.y - trNow.y)
            let closeSide: CGFloat = 30
            let closeMinX = bounds.width - closeSide - 8
            let topBand = CGRect(x: 0, y: 0, width: max(0, closeMinX - 4), height: 72)
            let edge: CGFloat = 24
            let leftStrip = CGRect(x: 0, y: 0, width: edge, height: bounds.height)
            let rightStrip = CGRect(x: bounds.width - edge, y: 0, width: edge, height: bounds.height)
            let bottomStrip = CGRect(x: 0, y: bounds.height - edge, width: bounds.width, height: edge)
            if topBand.contains(pt) || leftStrip.contains(pt) || rightStrip.contains(pt)
                || bottomStrip.contains(pt) {
                return !resizeGrabber.frame.contains(pt)
            }
            // Außerhalb des Rasters: Ziehen überall dort, wo nichts Klickbares liegt.
            if gridScroll.frame.contains(pt) && !detailVisible { return false }
            var v: UIView? = hitTest(pt, with: nil)
            while let cur = v, cur !== self {
                if cur is UIControl { return false }
                // V237 (#1): Scroll-/Text-/Web-Inhalte gehören NIE dem Fenster-
                // Drag: TextViews (UIScrollView-Subklasse!), Chat-/Sidebar-/
                // Raster-ScrollViews und die WebView bekamen sonst den Pan
                // geklaut — genau deshalb war keine Textmarkierung möglich und
                // die Sidebar ließ sich nicht scrollen. Ziehen bleibt über
                // Kopfband + Randstreifen (oben) zuverlässig möglich.
                if cur is UIScrollView || cur is WKWebView { return false }
                if cur === resizeGrabber { return false }
                v = cur.superview
            }
            return true
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// V238 (#1): Press-Feedback- und Verlauf-Auswahl-Gesten dürfen parallel
    /// zu Scroll-/Textgesten laufen (sie ändern nur Feedback/Auswahl-Zustand,
    /// die Touches selbst bleiben unangetastet).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is GlobePressFeedbackGestureRecognizer
            || otherGestureRecognizer is GlobePressFeedbackGestureRecognizer { return true }
        // V240 (#2): Die Verlauf-Auswahl läuft EXKLUSIV (kein Parallel zum
        // Scroll-Pan / zur nativen Auswahl) — wer zuerst erkennt, besitzt
        // den Touch. Vorher: true → Scroll + Auswahl kämpften gleichzeitig.
        return false
    }

    // MARK: - Lifecycle

    /// Erneute Aktivierung = Ausgangszustand (Position/Größe zurückgesetzt).
    /// V209 (#8c): Das Fenster wird im übergebenen HOST eingehängt (NotebookView), damit
    /// Lasso-Bar, Bar 3 und Squeeze-Bar darüber liegen können — nicht mehr auf UIWindow-Ebene.
    static func present(in host: UIView, reset: Bool) -> GlobeWindowView {
        if let existing = host.subviews.compactMap({ $0 as? GlobeWindowView }).first {
            // V221 (#6): „Wiederöffnung stellt ALLE Zustände wieder her (Größe, Position,
            // Modus, eingeklappt)" — das Fenster wird beim Schließen nur VERSTECKT, nie
            // zerstört; hier bleibt also alles erhalten (nur Sichtbarkeit + On-Screen).
            // V223 (#8): „das Fenster poppt so rein … weicher einblenden" — alpha 0
            // VOR dem Unhide, damit kein Vollbild-Frame blitzt; der Caller faded ein.
            existing.alpha = 0
            existing.isHidden = false
            if reset {
                existing.frame = existing.initialFrame
            }
            existing.clampFullyOnScreen()
            // V234 (#3a): Falls eine Resize-Geste beim Schließen nicht sauber
            // endete, das aufgeschobene Inhalts-Layout jetzt final nachholen.
            if existing.isResizing {
                existing.setLiveResizeActive(false)
            }
            host.bringSubviewToFront(existing)
            return existing
        }
        let view = GlobeWindowView(frame: .zero)
        let size = defaultSize
        let origin = CGPoint(x: round((host.bounds.width - size.width) * 0.5),
                             y: round(host.bounds.height * 0.14))
        view.frame = CGRect(origin: origin, size: size)
        view.initialFrame = view.frame
        // V227 (#9): vor dem Einhängen auf 0 — kein Vollbild-Frame beim ersten Öffnen.
        view.alpha = 0
        host.addSubview(view)
        return view
    }

    /// V227 (#9): Sichtbares Einblenden per expliziter Opacity-Animation.
    /// Das frühere `UIView.animate` im selben Runloop wie Unhide/Alpha-0 wurde
    /// vom Compositor verworfen — das Fenster „tauchte sofort auf".
    func fadeIn() {
        layer.removeAnimation(forKey: "goodnotes.globeFadeIn")
        alpha = 1
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        // V233 (#2): 0.3 s wirkte beim Öffnen träge — 0.2 s bleibt weich,
        // fühlt sich aber sofort da an.
        animation.duration = 0.2
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "goodnotes.globeFadeIn")
    }

    /// Laufende Einblendung abbrechen (Schließen geht immer vor).
    func cancelFadeIn() {
        layer.removeAnimation(forKey: "goodnotes.globeFadeIn")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let closeSide: CGFloat = 30
        closeButton.frame = CGRect(x: w - closeSide - 8, y: 8, width: closeSide, height: closeSide)
        contentArea.frame = CGRect(x: 0, y: 0, width: w, height: h)
        // Greifer behält seinen Abstand zum unteren/rechten Rand (wächst mit dem Fenster).
        let grabberSide: CGFloat = 26
        resizeGrabber.frame = CGRect(x: w - grabberSide - 10, y: h - grabberSide - 10,
                                     width: grabberSide, height: grabberSide)
        grabberGlyph.frame = resizeGrabber.bounds.insetBy(dx: 5, dy: 5)

        // V211 (#5): Raster IMMER 3 Spalten („die Felder sollen 3 Spalten sein, nicht
        // zwei"), Text im Feld, Titel passend skaliert; zu schmal → einspaltige Liste
        // mit Scrollen („Wenn das Fenster zu Klein wird zu einer Liste mit Scrollen").
        gridScroll.frame = CGRect(x: 16, y: 58, width: max(40, w - 32), height: max(40, h - 76))
        let gw = gridScroll.bounds.width
        let listMode = gw < 240
        let cols: CGFloat = listMode ? 1 : 3
        let spacing: CGFloat = 10
        let cellW = floor((gw - spacing * (cols - 1)) / cols)
        let cellH = listMode ? 56 : cellW
        for (i, btn) in gridButtons.enumerated() {
            let col = CGFloat(i % Int(cols))
            let row = CGFloat(i / Int(cols))
            btn.frame = CGRect(x: col * (cellW + spacing), y: row * (cellH + spacing),
                               width: cellW, height: cellH)
        }
        let contentH = ceil(CGFloat(gridButtons.count) / cols) * (cellH + spacing) + spacing
        gridScroll.contentSize = CGSize(width: gw, height: contentH)

        // Detail-Seite füllt den Inhalt; Rück-Button oben links wie der ✕-Button.
        detailView.frame = CGRect(x: 0, y: 0, width: w, height: h)
        let backSide: CGFloat = 30
        backButton.frame = CGRect(x: 8, y: 8, width: backSide, height: backSide)
        // V214 (#3): Prompt + „Abspielen" ZENTRIERT. V215 (#3): „Text links und rechts
        // mehr Abstand … alles von der Höhe her mittig zentriert" — der Block
        // (Prompt + Feld + Abspielen) sitzt VERTIKAL MITTIG in der Detail-Fläche.
        let pad: CGFloat = 14
        let topY: CGFloat = 8 + backSide + 14
        let blockH: CGFloat = 38 + 10 + 38 + 10 + 36
        let blockY = topY + max(0, round((h - topY - pad - blockH) * 0.5))
        videoPromptLabel.frame = CGRect(x: pad, y: blockY, width: w - pad * 2, height: 38)
        videoLinkField.frame = CGRect(x: pad, y: blockY + 48, width: w - pad * 2, height: 38)
        playButton.frame = CGRect(x: round((w - 132) * 0.5), y: blockY + 96, width: 132, height: 36)
        // V217 (Web): Mini-Browser-Layout — Adresszeile oben, WebView darunter.
        if !browserWebView.isHidden {
            // V218 (#9): Go-Button WEG — rechts neben Reload sitzt jetzt der Pfeil-
            // nach-oben (blendet die Link-Zeile aus = mehr Platz); mittig oben ein
            // kleiner Pfeil-nach-unten zum Wiedereinblenden.
            // V222 (#4b): „Wenn genug Platz ist, sollten die Sachen alle zwischen
            // Zurück und Kreuz sein. Also bei Zurück Vorwärts Linkfeld neuladen und
            // nach oben. Und wenn nicht, dann halt unter Zurück." — bei genug Breite
            // liegt die GESAMTE Browser-Zeile in der Titelleiste zwischen backButton
            // (x 8..38) und closeButton (ab w-38); sonst zweite Zeile unter Zurück.
            let btnSide: CGFloat = 30
            let wideRow = w >= 330
            let rowY: CGFloat = wideRow ? 8 : 52
            if wideRow {
                backButton.frame = CGRect(x: 8, y: 8, width: btnSide, height: btnSide)
                var bx: CGFloat = 8 + btnSide + 6
                browserBackButton.frame = CGRect(x: bx, y: rowY, width: btnSide, height: btnSide)
                bx += btnSide + 4
                browserForwardButton.frame = CGRect(x: bx, y: rowY, width: btnSide, height: btnSide)
                bx += btnSide + 6
                // V222-Nachbesserung (Run 4a): hide lag bei w-8-btnSide = w-38 —
                // EXAKT auf `closeButton` (w-closeSide-8 = w-38). Rechte Cluster
                // müssen LINKS von close enden: 4 pt Abstand zu close, reload 4 pt
                // links von hide (hide ≈ w-72, reload ≈ w-106).
                browserHideBarButton.frame = CGRect(x: w - closeSide - 8 - 4 - btnSide, y: rowY,
                                                    width: btnSide, height: btnSide)
                browserReloadButton.frame = CGRect(x: browserHideBarButton.frame.minX - 4 - btnSide,
                                                   y: rowY, width: btnSide, height: btnSide)
                browserAddressField.frame = CGRect(x: bx, y: rowY,
                                                   width: max(60, browserReloadButton.frame.minX - 6 - bx),
                                                   height: btnSide)
            } else {
                var bx: CGFloat = 16
                browserBackButton.frame = CGRect(x: bx, y: rowY, width: btnSide, height: btnSide)
                bx += btnSide + 6
                browserForwardButton.frame = CGRect(x: bx, y: rowY, width: btnSide, height: btnSide)
                bx += btnSide + 6
                browserHideBarButton.frame = CGRect(x: w - 16 - btnSide, y: rowY,
                                                    width: btnSide, height: btnSide)
                browserReloadButton.frame = CGRect(x: w - 16 - btnSide * 2 - 6, y: rowY,
                                                   width: btnSide, height: btnSide)
                browserAddressField.frame = CGRect(x: bx, y: rowY,
                                                   width: max(60, browserReloadButton.frame.minX - 6 - bx),
                                                   height: btnSide)
            }
            // V222 (#4d): „Der Pfeil nach unten Button ist nur halb sichtbar. Bitte
            // kleiner und weiter nach oben. Aber dennoch gut zu treffen." — kleiner
            // Chip direkt an der Oberkante, Trefferfläche über `GlobePaddedHitButton`.
            browserShowBarButton.frame = CGRect(x: round((w - 24) * 0.5), y: 1, width: 24, height: 12)
            let rowH = btnSide + 8
            let barY: CGFloat = browserBarHidden ? 52 - rowH : (rowY + btnSide + 8)
            for v in [browserBackButton as UIView, browserForwardButton, browserReloadButton,
                      browserAddressField, browserHideBarButton] {
                v.isHidden = browserBarHidden
            }
            browserShowBarButton.isHidden = !browserBarHidden
            browserProgress.frame = CGRect(x: 16, y: barY - 3, width: w - 32, height: 3)
            browserWebView.frame = CGRect(x: 0, y: barY, width: w, height: max(40, h - barY))
        }
        // V216 (G3): KI-Chat-Layout — Box unten, Plus links, Absenden links neben dem
        // Resize-Greifer, „Wie kann ich dir helfen?" zentral, „Chats:"-Seite von links.
        if !chatInputTextView.isHidden {
            let backSideL: CGFloat = 30
            // V224 (#7): Sync-Status oben rechts neben dem Zurück-Button.
            chatSyncLabel.frame = CGRect(x: 46, y: 8, width: max(40, w - 46 - 46), height: 30)
            // V218 (#9) / V226 (#7c): „auch oben wird der Verlauf unnötig
            // geklippt" — der Chats/Menü-Button wandert NEBEN den Zurück-Button
            // in die Kopfzeile (die Sync-Zeile daneben ist immer unsichtbar), damit
            // der Verlauf bis knapp unter die Kopfzeile reichen kann.
            // V221 (#6): „Menü-Button quadratisch" — 30×30 wie alle anderen Knöpfe.
            chatMenuButton.frame = CGRect(x: 8 + backSideL + 8, y: 8, width: 30, height: 30)
            // V238 (#1): Kopier-Leiste der Verlauf-Auswahl — unten, über der
            // Eingabe-Zeile (Frame-Logik weiter unten bei `stackBottom`).
            // V218 (#9): „Wie kann ich dir helfen?" NUR beim KI-Assistenten.
            chatHelpLabel.frame = CGRect(x: 0, y: round(h * 0.5) - 20, width: w, height: 40)
            chatHelpLabel.isHidden = !chatAttachments.isEmpty || !chatMessageViews.isEmpty
            // Bottom-Row: [Plus 30][Textbox][Absenden 30][Greifer 26]
            let sendSide: CGFloat = 30
            let plusSide: CGFloat = 30
            let grabberSide: CGFloat = 26
            let maxChatH = max(30, floor(h * 0.5))
            chatInputH = min(max(30, chatInputH), maxChatH)
            chatInputTextView.isScrollEnabled = chatInputH >= maxChatH - 0.5
            let bottomY = h - 38
            let inputY = bottomY - (chatInputH - 30)
            chatPlusButton.frame = CGRect(x: 8, y: bottomY, width: plusSide, height: plusSide)
            // Absenden LINKS neben dem Resize-Greifer.
            let sendX = w - grabberSide - 10 - 8 - sendSide
            chatSendButton.frame = CGRect(x: sendX, y: bottomY, width: sendSide, height: sendSide)
            chatInputTextView.frame = CGRect(x: 8 + plusSide + 8, y: inputY,
                                             width: max(60, sendX - 8 - (8 + plusSide + 8)),
                                             height: chatInputH)
            // V230 (#5): Die Eingabezeile liegt ÜBER dem Titel „Wie kann ich dir
            // helfen?" (das Label wurde nach dem Eingabefeld hinzugefügt und lag
            // darüber, sobald die wachsende Eingabe die Fenstermitte erreichte).
            // Bei Überlappung wird der Titel zusätzlich ausgeblendet.
            detailView.bringSubviewToFront(chatPlusButton)
            detailView.bringSubviewToFront(chatInputTextView)
            detailView.bringSubviewToFront(chatSendButton)
            if inputY < chatHelpLabel.frame.maxY { chatHelpLabel.isHidden = true }
            // V224 (#7): Verlauf zwischen oberer Zeile und der Limit-Zeile.
            let stackBottom = inputY - (chatAttachments.isEmpty ? 0 : (56 + 8))
            // V225 (#6h): „Balken direkt über Eingabe, ‚Nutzungslimits: X % übrig'
            // linksbündig" — Balken direkt an der Eingabe, Textzeile darüber, darüber
            // der Min-Countdown.
            // V226 (#7i): „mach den Nutzungslimit-Balken ein bisschen kürzer, nicht
            // direkt an den Rand des Fensters" — 20 pt Einzug statt 8.
            // V226 (#7j): „wenn das Fenster so klein ist, dann muss der
            // Nutzungslimit-Balken vorübergehend ausgeblendet werden".
            // V226 (#7b): „Verlauf wird über dem Nutzungslimit-Balken zu früh
            // geklippt" — der Min-Countdown wandert in die Label-Zeile (die bei
            // Blockade ausgeblendet wird), damit der Verlauf bis knapp an die
            // Limit-Zeile heranreicht.
            let tinyWindow = w < 260 || h < 220
            let limitsSynced = AIChatService.shared.isSynced
            chatDailyBarBack.frame = CGRect(x: 20, y: stackBottom - 14, width: w - 40, height: 6)
            chatDailyBarFill.frame = CGRect(x: 0, y: 0,
                                            width: round(max(0, min(1, chatDayFraction)) * max(0, w - 40)),
                                            height: 6)
            // V228 (#5h): Das Limit-Label sitzt ein Stück nach rechts, über
            // dem Balken (Balken beginnt bei x=20) statt bündig am Fensterrand.
            chatDailyLabel.frame = CGRect(x: 20, y: stackBottom - 34, width: w - 36, height: 18)
            chatRateLabel.frame = CGRect(x: 8, y: stackBottom - 34, width: w - 16, height: 18)
            // V227 (#8): Während einer Limit-Sperre ersetzt der Text (Countdown/
            // Tagesmeldung) den Balken vollständig.
            // V238 (#1): OHNE echte Tagesdaten kein 100-%-Balken — dieses Layout
            // überschrieb bisher das `hasDayLimitData`-Gate aus
            // `refreshChatChrome` bei jedem Layout und zeigte ewig 100,0 %.
            let hasDayData = AIChatService.shared.hasDayLimitData
            chatDailyBarBack.isHidden = !limitsSynced || !hasDayData || tinyWindow || !chatRateLabel.isHidden
            chatDailyLabel.isHidden = !limitsSynced || !hasDayData || tinyWindow || !chatRateLabel.isHidden
            // V226 (#7c): „auch oben wird der Verlauf unnötig geklippt" — Verlauf
            // reicht jetzt von knapp unter der Kopfzeile (44) bis knapp über die
            // Limit-Textzeile (stackBottom-38).
            // V239 (#1): Die Limit-Zone belegt nur Platz, wenn sie sichtbar
            // ist (Balken/Label oder Sperr-Text) — ohne Tagesdaten reicht der
            // Verlauf bis direkt an die Eingabe statt 38 pt Reserve.
            let limitZoneH: CGFloat = (!chatDailyBarBack.isHidden || !chatDailyLabel.isHidden
                                       || !chatRateLabel.isHidden) ? 38 : 0
            chatHistoryScroll.frame = CGRect(x: 8, y: 44, width: w - 16,
                                             height: max(30, stackBottom - limitZoneH - 44))
            layoutChatMessages()
            // V225 (#6c): Fehler-Frame mittig über das GESAMTE Fenster (wenig Abstand).
            let errW = max(80, w - 40)
            let errTextH = ceil(chatErrorLabel.sizeThatFits(
                CGSize(width: errW - 56, height: h)).height)
            let errH = max(64, errTextH + 28)
            chatErrorOverlay.frame = CGRect(x: 20, y: round((h - errH) * 0.5),
                                            width: errW, height: errH)
            chatErrorIcon.frame = CGRect(x: 14, y: round((errH - 22) * 0.5), width: 22, height: 22)
            chatErrorLabel.frame = CGRect(x: 14 + 22 + 8, y: 14,
                                          width: errW - 56, height: errTextH)
            // V226 (#7g): „die Bilder sollen größer sein, ein kleines Stück größer" —
            // 52×52 (statt 44×44), Abstand 62; rotes Entfernen-Kreuz 24×24.
            let chipsH: CGFloat = chatAttachments.isEmpty ? 0 : (56 + 8)
            chatAttachmentsBar.frame = CGRect(x: 8, y: inputY - chipsH,
                                              width: w - 16, height: chipsH)
            chatAttachmentsBar.isHidden = chatAttachments.isEmpty
            for (i, chip) in chatChipViews.enumerated() {
                chip.frame = CGRect(x: CGFloat(i) * 62, y: 3, width: 52, height: 52)
                if i < chatChipCloseButtons.count {
                    chatChipCloseButtons[i].frame = CGRect(x: CGFloat(i) * 62 + 34, y: -3,
                                                           width: 24, height: 24)
                }
            }
            // V219 (#5): Sidebar = Slide + Fade (Alpha/Transform steuert
            // `applyChatSidebarState`, das Layout setzt NUR Frames — nie isHidden-Pops).
            // V221 (#6): „Seitenleiste IMMER gleiche Breite, über unteren Bereich
            // (Plus/TextBox) hinweg" — konstante Breite (220 pt, nur bei winzigen
            // Fenstern begrenzt) und volle Höhe über der Eingabezeile.
            let sbW = max(150, min(220, floor(w * 0.8)))
            // V223 (#8): „Button-Spam → Sidebar verrutscht nach rechts" — ROOT CAUSE:
            // `frame` auf eine view MIT slide-transform ist undefined und kumuliert bei
            // Layouts mitten in der Animation. bounds/center sind transform-sicher.
            chatSidebarView.bounds = CGRect(x: 0, y: 0, width: sbW, height: h)
            chatSidebarView.center = CGPoint(x: sbW * 0.5, y: h * 0.5)
            // V229 (#4): Neuer-Chat-Knopf oben, Trennlinie, „Ältere Chats",
            // Scroll-Frame (bis zum Einstellungen-Bereich geklippt), unten
            // fixiert der Einstellungen-Knopf außerhalb des Scrolls.
            // V230 (#5): Kopf (Neuer Chat + Trennlinie + „Ältere Chats") liegt
            // im Scroll-INHALT und geht beim Scrollen mit nach oben, statt
            // fest über der Liste zu kleben. Die Zeilen beginnen darunter
            // (Versatz 88 in `layoutChatSidebarRows`).
            let sbPad: CGFloat = 10
            chatSidebarNewButton.frame = CGRect(x: sbPad, y: 4,
                                                width: max(60, sbW - sbPad * 2), height: 40)
            chatSidebarDivider.frame = CGRect(x: sbPad, y: 52,
                                              width: max(40, sbW - sbPad * 2), height: 0.6)
            chatSidebarSectionTitle.frame = CGRect(x: sbPad + 2, y: 60,
                                                   width: max(60, sbW - sbPad * 2 - 4), height: 20)
            let settingsH: CGFloat = 40
            let settingsY = max(130, h - settingsH - 10)
            chatSidebarScroll.frame = CGRect(x: 0, y: 44, width: sbW,
                                             height: max(1, settingsY - 44))
            chatSidebarSettingsButton.frame = CGRect(x: sbPad, y: settingsY,
                                                     width: max(60, sbW - sbPad * 2), height: settingsH)
            layoutChatSidebarRows()
            // V221 (#6): „Seitenleiste offen → Menü bleibt, KEIN ✕ (Pfeil-zurück regelt)"
            // — das ✕ der Seitenleiste entfällt; der Hamburger bleibt sichtbar und
            // bedienbar (liegt ÜBER der Seitenleiste), der Zurück-Knopf schließt sie.
            chatSidebarCloseButton.isHidden = true
            chatSidebarDim.frame = CGRect(x: sbW, y: 0,
                                          width: max(0, w - sbW), height: h)
            // V223 (#8): „sie muss über allem liegen, nicht dahinter" — Sidebar als
            // Letztes nach vorn (über Chat-Verlauf/Eingabezeile/Anhänge).
            detailView.bringSubviewToFront(chatSidebarDim)
            detailView.bringSubviewToFront(chatSidebarView)
            // V224 (#6): Der Zurück-Button ist das EINZIGE über der Sidebar (sie
            // war sonst nicht schließbar, weil er dahinter lag) + „Chats:" rechts
            // daneben (siehe chatSidebarTitle-Frame oben).
            detailView.bringSubviewToFront(backButton)
            if !chatSidebarVisible {
                detailView.bringSubviewToFront(chatMenuButton)
            }
        }
        if playerView.isHidden {
            playerView.frame = CGRect(x: pad, y: topY + 144, width: w - pad * 2,
                                      height: max(0, h - topY - 144 - pad))
            videoCollapseButton.isHidden = true
            videoExpandButton.isHidden = true
        } else {
            videoPromptLabel.isHidden = true
            videoLinkField.isHidden = true
            playButton.isHidden = true
            if videoCollapsed {
                // V221 (#6): „Ränder direkt ans Video" — das Fenster liegt auf dem
                // Video-Rect, der Player füllt es komplett aus.
                playerView.frame = CGRect(x: 0, y: 0, width: w, height: h)
                videoCollapseButton.isHidden = true
                videoExpandButton.isHidden = false
                videoExpandButton.frame = CGRect(x: round((w - 24) * 0.5), y: 1,
                                                 width: 24, height: 12)
            } else {
                playerView.frame = CGRect(x: pad, y: topY, width: w - pad * 2,
                                          height: max(0, h - topY - pad))
                // V222 (#4c): „Pfeil nach oben Knopf: Nicht im Video, sondern über
                // dem Video und zwar in der Leiste." — in die Titelleiste (topBar) neben
                // Zurück/Kreuz, NICHT auf die Video-Fläche.
                videoCollapseButton.isHidden = false
                videoCollapseButton.frame = CGRect(x: round((w - 30) * 0.5), y: 2,
                                                   width: 30, height: 28)
                videoExpandButton.isHidden = true
            }
        }
        // V221 (#6): „während jeder Einklappung (Web+YouTube) KEIN Pfeil-zurück-Button".
        backButton.isHidden = (!browserWebView.isHidden && browserBarHidden)
            || (!playerView.isHidden && videoCollapsed)
        // V219 (#5): ✕ und Resize-Greifer liegen GARANTIERT obenauf (Greifer sonst
        // unter WebView-Inhalt = „nicht sichtbar"-Eindruck).
        bringSubviewToFront(closeButton)
        bringSubviewToFront(resizeGrabber)
        // V221 (#6): „Lasso-Bar IMMER über dem Fenster" — der Host heilt die Z-Ordnung
        // nach JEDEM Layout (sonst liegt das Fenster nach eigenen bringSubviewToFront-
        // Läufen über der Lasso-Bar).
        onEnsureZOrder?()
    }

    // MARK: - V219 (#5): Tastatur-Vermeidung
    // „Öffnet man das Fenster beim Schreiben … rutscht das Fenster nicht hoch wenn
    // die Tastatur da ist." — das Fenster weicht der Tastatur selbstständig aus.
    private var keyboardShiftY: CGFloat = 0
    private var observersInstalled = false
    func installKeyboardObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(globeKeyboardWillChange(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(globeKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func globeKeyboardWillHide(_ note: Notification) {
        applyKeyboardShift(0, note: note)
    }

    @objc private func globeKeyboardWillChange(_ note: Notification) {
        guard let frameEnd = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        guard superview != nil else { return }
        let screenFrame = superview!.convert(frameEnd, from: nil)
        let kbTop = screenFrame.minY
        // V221 (#6): „Fenster nur so viel hoch, dass die TEXTBOX über der Tastatur ist" —
        // Ziel ist die AKTIVE Textbox (Chat-Box, Video-Link, Adressfeld), nicht das ganze
        // Fenster. Gerechnet wird mit der UNGESCHOBENEN Lage (aktuelle Verschiebung
        // rausgerechnet), sonst pendelt das Fenster bei jedem Tastatur-Event.
        // V228 (#5j): Das Fenster weicht NUR aus, wenn in der EIGENEN
        // Chat-Textbox geschrieben wird — nicht bei Text in anderen Feldern.
        let field: UIView? = (!chatInputTextView.isHidden && chatInputTextView.isFirstResponder)
            ? chatInputTextView : nil
        let targetMaxY = field.map { $0.convert($0.bounds, to: superview!).maxY + keyboardShiftY }
            ?? (frame.maxY + keyboardShiftY)
        let needed = max(0, targetMaxY - kbTop + 10)
        applyKeyboardShift(needed, note: note)
    }

    private func applyKeyboardShift(_ shift: CGFloat, note: Notification) {
        guard shift != keyboardShiftY else { return }
        let delta = shift - keyboardShiftY
        keyboardShiftY = shift
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        UIView.animate(withDuration: max(0.05, duration), delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.frame.origin.y -= delta
        }
    }

    // MARK: - V213 (#4): YouTube-Wiedergabe im Weltkugel-Fenster

    @objc private func playTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeImpactHaptic()
        guard let text = videoLinkField.text, !text.trimmingCharacters(in: .whitespaces).isEmpty,
              let videoID = Self.youtubeVideoID(from: text) else {
            // Ungültiger Link — Feld kurz visuell anmahnen.
            UIView.animate(withDuration: 0.09, animations: {
                self.videoLinkField.layer.borderColor = UIColor.systemRed.cgColor
            }) { _ in
                UIView.animate(withDuration: 0.3) {
                    self.videoLinkField.layer.borderColor =
                        UIColor.white.withAlphaComponent(0.22).cgColor
                }
            }
            return
        }
        videoLinkField.resignFirstResponder()
        // V215 (#3): „es kommt immer noch Fehler 153" — YouTube verlangt seit 2025 einen
        // HTTP-Referer auf Embed-Anfragen. Eine DIREKTE Top-Level-Anfrage trägt KEINEN
        // Referer (deshalb half V214s loadRequest nicht). GOOGLE-DOKU-FIX: lokales
        // HTML mit `baseURL` = https://<Bundle-ID> — die IFrame-Anfrage trägt damit
        // automatisch den Referer; zusätzlich `widget_referrer` + Referrer-Policy.
        let appReferrer = ("https://" + (Bundle.main.bundleIdentifier
            ?? "de.mertastudios.goodnotes.betav29")).lowercased()
        let referrerEnc = appReferrer.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let html = "<html><head>"
            + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no\">"
            + "<meta name=\"referrer\" content=\"strict-origin-when-cross-origin\"></head>"
            + "<body style=\"margin:0;background:#000;overflow:hidden\">"
            + "<iframe style=\"position:absolute;inset:0;width:100%;height:100%;border:0\""
            + " src=\"https://www.youtube.com/embed/\(videoID)?playsinline=1&autoplay=1&rel=0&widget_referrer=\(referrerEnc)\""
            + " referrerpolicy=\"strict-origin-when-cross-origin\""
            + " allow=\"autoplay; encrypted-media; picture-in-picture\" allowfullscreen></iframe>"
            + "</body></html>"
        playerView.customUserAgent = "Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X)"
            + " AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        playerView.loadHTMLString(html, baseURL: URL(string: appReferrer))
        playerView.isHidden = false
        setNeedsLayout()
    }

    /// YouTube-Video-ID aus allen gängigen Link-Formen (watch?v=, youtu.be/, shorts/, embed/).
    static func youtubeVideoID(from text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: t), let host = url.host?.lowercased() else { return nil }
        if host.contains("youtu.be") {
            let id = url.lastPathComponent
            return (10...12).contains(id.count) ? id : nil
        }
        if host.contains("youtube.com") || host.contains("youtube-nocookie.com") {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                if let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
                   (6...15).contains(v.count) {
                    return v
                }
                let parts = url.pathComponents.filter { $0 != "/" }
                if let idx = parts.firstIndex(of: "embed"), idx + 1 < parts.count {
                    return parts[idx + 1]
                }
                if let idx = parts.firstIndex(of: "shorts"), idx + 1 < parts.count {
                    return parts[idx + 1]
                }
                if let idx = parts.firstIndex(of: "live"), idx + 1 < parts.count {
                    return parts[idx + 1]
                }
            }
        }
        return nil
    }

    // V218 (#9): „Klick ins Adressfeld markiert gesamten Text."
    func textFieldDidBeginEditing(_ textField: UITextField) {
        guard textField === browserAddressField else { return }
        DispatchQueue.main.async { textField.selectAll(nil) }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        // V217 (Web): Return in der Adressleiste lädt die Seite.
        if textField === browserAddressField {
            browserLoadFromAddressField()
        }
        return true
    }

    // MARK: - V217 (Web): Mini-Browser-Aktionen

    private func browserLoadFromAddressField() {
        var text = (browserAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !text.contains("://") {
            text = "https://" + text
        }
        guard let url = URL(string: text) else { return }
        // V218 (#9): „zuletzt gesuchte Seite" merken.
        UserDefaults.standard.set(text, forKey: Self.browserLastURLKey)
        browserWebView.load(URLRequest(url: url))
    }

    @objc private func browserGoTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        browserLoadFromAddressField()
    }

    @objc private func browserReloadTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        if browserWebView.url != nil {
            browserWebView.reload()
        } else {
            browserLoadFromAddressField()
        }
    }

    @objc private func browserBackTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        if browserWebView.canGoBack {
            browserWebView.goBack()
        }
    }

    @objc private func browserForwardTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        if browserWebView.canGoForward {
            browserWebView.goForward()
        }
    }

    // MARK: - V217 (Web): Navigation-Status

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === browserWebView else { return }
        browserAddressField.text = webView.url?.absoluteString
        if let s = webView.url?.absoluteString {
            UserDefaults.standard.set(s, forKey: Self.browserLastURLKey)
        }
        browserProgress.isHidden = true
        browserBackButton.isEnabled = webView.canGoBack
        browserForwardButton.isEnabled = webView.canGoForward
        browserBackButton.alpha = webView.canGoBack ? 1 : 0.45
        browserForwardButton.alpha = webView.canGoForward ? 1 : 0.45
    }

    // V221 (#6): „externe Links im hiesigen Browser halten" — neue Fenster/`_blank`-
    // Ziele werden in DERSEM WKWebView geladen statt außerhalb der App.
    func webView(_ webView: WKWebView, createWebViewFor configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Standard-URL-Schemata (tel:, mailto: …) bleiben dem System überlassen —
        // alles andere läuft IMMER im hiesigen Browser.
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === browserWebView else { return }
        browserProgress.progress = 0
        browserProgress.isHidden = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === browserWebView else { return }
        browserProgress.isHidden = true
    }

    // MARK: - Detail-Seite (V211 #5): Überblenden + Zurück

    // MARK: - V215 (#3): KI-Chat

    @objc private func chatPlusTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeImpactHaptic()
        // Plus-Button → Foto-Galerie, max. 3 Bilder insgesamt.
        guard chatAttachments.count < 3 else { return }
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = max(1, 3 - chatAttachments.count)
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        var responder: UIResponder? = next
        while let cur = responder {
            if let vc = cur as? UIViewController {
                vc.present(picker, animated: true)
                return
            }
            responder = cur.next
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let free = 3 - chatAttachments.count
        for result in results.prefix(max(0, free)) {
            result.itemProvider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                guard let image = object as? UIImage else { return }
                DispatchQueue.main.async {
                    guard let self, self.chatAttachments.count < 3 else { return }
                    self.chatAttachments.append(image)
                    self.refreshChatAttachments()
                    self.setNeedsLayout()
                }
            }
        }
    }

    private func refreshChatAttachments() {
        for chip in chatChipViews { chip.removeFromSuperview() }
        for btn in chatChipCloseButtons { btn.removeFromSuperview() }
        chatChipViews = []
        chatChipCloseButtons = []
        for (index, image) in chatAttachments.enumerated() {
            let chip = UIImageView(image: image)
            // V238 (#1): Bild antippen → Großansicht (Lightbox).
            chip.isUserInteractionEnabled = true
            chip.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(chatImageTapped(_:))))
            chip.contentMode = .scaleAspectFill
            chip.clipsToBounds = true
            chip.layer.cornerRadius = 8
            chip.layer.borderWidth = 1
            chip.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
            chatAttachmentsBar.addSubview(chip)
            chatChipViews.append(chip)
            let close = UIButton(type: .system)
            // V216 (G3): Abschluss-Badge — „Rotes Kreuz, weiße Füllung, roter
            // Hintergrund": weißer Kreis + rotes Kreuz auf rotem Ring/Platte.
            // V226 (#7g): „roten Hintergrund haben und weiß sein und kein Schatten".
            close.setImage(UIImage(systemName: "xmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)),
                for: .normal)
            close.tintColor = UIColor.white
            close.backgroundColor = UIColor.systemRed
            close.layer.cornerRadius = 12
            close.layer.borderWidth = 0
            close.layer.borderColor = nil
            close.layer.shadowOpacity = 0
            close.tag = index
            close.addTarget(self, action: #selector(chatChipCloseTapped(_:)), for: .touchUpInside)
            chatAttachmentsBar.addSubview(close)
            chatChipCloseButtons.append(close)
            // V216 (G3): Größen-Animation beim Erscheinen.
            chip.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
            close.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
            chip.alpha = 0
            close.alpha = 0
            UIView.animate(withDuration: 0.32, delay: 0,
                           usingSpringWithDamping: 0.62, initialSpringVelocity: 0.8) {
                chip.transform = .identity
                close.transform = .identity
                chip.alpha = 1
                close.alpha = 1
            }
        }
        setNeedsLayout()
    }

    @objc private func chatChipCloseTapped(_ sender: UIButton) {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        // Kleines ✕ am Vorschau-Feld löscht genau dieses Bild.
        let index = sender.tag
        guard index >= 0 && index < chatAttachments.count else { return }
        // V216 (G3): Größen-Animation beim Verschwinden.
        if index < chatChipViews.count {
            let chip = chatChipViews[index]
            let badge = index < chatChipCloseButtons.count ? chatChipCloseButtons[index] : nil
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState]) {
                chip.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
                chip.alpha = 0
                badge?.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
                badge?.alpha = 0
            } completion: { [weak self] _ in
                guard let self else { return }
                self.chatAttachments.remove(at: index)
                self.refreshChatAttachments()
                self.setNeedsLayout()
            }
            return
        }
        chatAttachments.remove(at: index)
        refreshChatAttachments()
        setNeedsLayout()
    }

    func textViewDidChange(_ textView: UITextView) {
        // V226 (#7k): „die maximalen Zeichen pro Nachricht stelle dort auch was
        // Realistisches ein" — Eingaben werden auf 4000 Zeichen begrenzt.
        if let t = textView.text, t.count > 4000 {
            textView.text = String(t.prefix(4000))
        }
        guard textView === chatInputTextView else { return }
        // V216 (G3): Box wächst mit den Zeilen bis zur halben Fensterhöhe, darüber
        // scrollt sie intern; kein Platzhalter mehr (zentrale Hilfe-Zeile stattdessen).
        let maxChatH = max(30, floor(detailView.bounds.height * 0.5))
        let fitW = textView.bounds.width > 1 ? textView.bounds.width : 200
        let fitting = ceil(textView.sizeThatFits(
            CGSize(width: fitW, height: .greatestFiniteMagnitude)).height)
        let target = min(max(30, fitting), maxChatH)
        if abs(target - chatInputH) > 0.5 {
            chatInputH = target
            setNeedsLayout()
        }
        // V224 (#7b): Senden nur bei ≥1 Zeichen.
        refreshChatChrome()
    }

    // MARK: - V224 (#7): KI-Chat-System

    @objc private func chatTextsChanged(_ note: Notification) {
        guard let tv = note.object as? UITextView, tv === chatInputTextView else { return }
        refreshChatChrome()
    }

    @objc private func chatServiceStateChanged() {
        refreshChatChrome()
    }

    /// Senden: Nachricht in den Verlauf, Text raus aus der Textbox, Antwort
    /// buchstabenweise (unregelmäßige ms). Ohne Anbieter/Key → Einstellungen.
    @objc private func chatSendTapped() {
        let text = chatInputTextView.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, !chatSendInFlight else { return }
        let service = AIChatService.shared
        // 7a/7c: ohne Anbieter → KI-Anbieter-Einstellungen; ohne Key ebenso.
        guard service.hasProvider, service.hasKeys else {
            onOpenAISettings?()
            return
        }
        // 7f: Min-/Tages-Limit erschöpft → gesperrt (Countdown/Meldung sichtbar,
        // Absenden-Knopf deaktiviert).
        let now = Date()
        if (service.minuteBlockedUntil ?? .distantPast) > now
            || (service.dayBlockedUntil ?? .distantPast) > now {
            refreshChatChrome()
            return
        }
        chatSendInFlight = true
        globeSelectionHaptic()
        // V226 (#7f): Bildanhänge MIT senden (JPEG, max. 5 — das Vision-Modell
        // unterstützt nur eine begrenzte Zahl Bilder pro Anfrage).
        let sentImages = Array(chatAttachments.prefix(5))
        let imageData: [Data] = sentImages.compactMap { $0.jpegData(compressionQuality: 0.82) }
        // V227 (#8): ERST Eingabe/Anhänge leeren + Layout setteln, DANN die
        // Nachricht anhängen und scrollen. Vorher änderte sich die Verlaufshöhe
        // mitten in der Scroll-Animation → Sprung statt Rutschen.
        chatInputTextView.text = ""
        chatInputH = 30
        chatAttachments.removeAll()
        refreshChatAttachments()
        textViewDidChange(chatInputTextView)
        layoutIfNeeded()
        appendChatMessage(role: "user", text: text, images: sentImages)
        chatHistory.append(AIChatMessage(role: "user", content: text, images: imageData))
        // V229 (#4): Verlauf sofort persistieren (nichts geht verloren).
        saveCurrentChat()
        refreshChatChrome()
        // V225 (#6i): 3 animierte Punkte + Status-Text an der KI-Position.
        showTypingIndicator()
        AIChatService.shared.send(history: chatHistory) { [weak self] outcome in
            guard let self else { return }
            self.chatSendInFlight = false
            self.hideTypingIndicator()
            switch outcome {
            case .success(let answer):
                self.chatHistory.append(AIChatMessage(role: "assistant", content: answer))
                self.saveCurrentChat()
                // V226 (#7e/#8): Markdown GERENDERT + „magischer" Kreis-Reveal
                // (kein Typewriter mehr).
                self.appendAIAnswer(answer)
            case .failure(let error):
                // V228 (#5i): KEIN mittlerer Fehler-Frame mehr — der Fehler
                // steht nur noch als Eintrag unten im Chatverlauf (weißer
                // Text + Warnsymbol links). V228 (#5k): Der Fehler wird
                // zusätzlich als System-Nachricht IN den Verlauf gegeben,
                // damit die KI beim nächsten Senden erfährt, dass sie nicht
                // antworten konnte.
                self.chatHistory.append(AIChatMessage(
                    role: "system",
                    content: "Hinweis: Die letzte Antwort konnte nicht erstellt werden. Fehlermeldung: \(error)"))
                self.saveCurrentChat()
                var displayError = error
                if let blocked = service.minuteBlockedUntil, blocked > Date() {
                    // V228 (#5i): Minutenlimit im Eintrag ausdrücklich nennen.
                    let secs = max(0, Int(ceil(blocked.timeIntervalSinceNow)))
                    displayError += " (Minutenlimit — du kannst wieder schreiben in \(secs) Sekunden.)"
                }
                self.appendChatErrorMessage(displayError)
                self.chatInputTextView.text = text
                self.textViewDidChange(self.chatInputTextView)
            }
            self.refreshChatChrome()
        }
    }

    /// Fügt eine Nachricht oben im Verlauf an (Dokument-Stil: neue unter die alten).
    /// V225 (#6c): „User rechts in grauem max. abgerundetem Frame; KI links nur Text;
    /// seitlich Abstand" — KEINE „Du:"-/„KI:"-Präfixe mehr (Position zeigt die Rolle).
    @discardableResult
    private func appendChatMessage(role: String, text: String,
                                   images: [UIImage] = []) -> UITextView {
        exitChatSelectionMode()
        let container = UIView()
        let isUser = role == "user"
        container.backgroundColor = isUser
            ? UIColor.white.withAlphaComponent(0.14)
            : .clear
        container.layer.cornerCurve = .continuous
        // V227 (#8): auswählbarer Text (Cursor + Kopieren), blauer Tint.
        let label = ChatSelectableTextView()
        label.font = UIFont.systemFont(ofSize: 16)
        label.textColor = .white
        label.text = text
        label.onSelectionChange = { [weak self] changedView in
            guard let self, !self.isApplyingCrossSelection, !self.isCrossChatSelectionActive else { return }
            // Native Markierung in dieser Nachricht gewinnt — nur sie bleibt.
            self.clearCrossSelection(except: changedView)
        }
        container.addSubview(label)
        // V226 (#7f): gesendete Bildanhänge als Vorschau in der Nutzer-Nachricht.
        var imageViews: [UIImageView] = []
        for img in images {
            let iv = UIImageView(image: img)
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.layer.cornerRadius = 8
            // V238 (#1): Bild antippen → Großansicht (Lightbox).
            iv.isUserInteractionEnabled = true
            iv.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(chatImageTapped(_:))))
            container.addSubview(iv)
            imageViews.append(iv)
        }
        chatHistoryScroll.addSubview(container)
        chatMessageViews.append((container, label, role, imageViews, nil))
        layoutChatMessages()
        // V226 (#7a): „sobald ich meine Nachricht absende, soll sie so weit
        // hochrücken, dass sie ganz oben ist, also dass man sie auch sieht" —
        // gesendete Nachrichten scrollen an die OBERKANTE des Verlaufs.
        if isUser {
            let targetY = max(0, container.frame.minY - 8)
            chatHistoryScroll.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
        } else {
            // V227 (#8): Anfang statt Ende zeigen (nicht ans Nachrichtenende springen).
            let targetY = max(0, container.frame.minY - 8)
            if abs(chatHistoryScroll.contentOffset.y - targetY) > 2 {
                chatHistoryScroll.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
            }
        }
        return label
    }

    /// V228 (#5b): Sanft von der AKTUELLEN Position aus zur Zielmarke
    /// scrollen (lange, weiche Animation statt Sprung). Wer gerade weit
    /// oberhalb liest (ältere Nachrichten), wird nicht weggerissen.
    private func gentlyScrollChatHistory(toContentY targetContentY: CGFloat) {
        let scroll = chatHistoryScroll
        let maxY = max(0, scroll.contentSize.height - scroll.bounds.height)
        let targetY = min(maxY, max(0, targetContentY - 8))
        let currentY = scroll.contentOffset.y
        // Deutlich über dem Ziel (ältere Nachrichten am Lesen) → stehen lassen.
        guard currentY <= targetY + max(240, scroll.bounds.height * 0.75) else { return }
        let distance = abs(targetY - currentY)
        guard distance > 2 else { return }
        let duration = min(1.15, max(0.45, distance / 1500.0))
        UIView.animate(withDuration: duration, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
            scroll.contentOffset = CGPoint(x: 0, y: targetY)
        }
    }

    /// V227 (#8): Fehler als Eintrag unten im Chatverlauf anhängen
    /// (auswählbar/kopierbar wie der Rest).
    /// V228 (#5i): Weißer Text + Warnsymbol links im Eintrag (statt orange
    /// ohne Symbol); der doppelte mittlere Fehler-Frame ist entfernt.
    private func appendChatErrorMessage(_ message: String) {
        exitChatSelectionMode()
        let container = UIView()
        container.backgroundColor = UIColor.systemRed.withAlphaComponent(0.14)
        container.layer.cornerRadius = 10
        container.layer.cornerCurve = .continuous
        container.layer.borderWidth = 1
        container.layer.borderColor = UIColor.systemRed.withAlphaComponent(0.55).cgColor
        let iconView = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill",
                                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)))
        iconView.tintColor = .systemOrange
        iconView.contentMode = .scaleAspectFit
        container.addSubview(iconView)
        let label = ChatSelectableTextView()
        label.font = UIFont.systemFont(ofSize: 12.5)
        label.textColor = .white
        label.text = message
        label.onSelectionChange = { [weak self] changedView in
            guard let self, !self.isApplyingCrossSelection, !self.isCrossChatSelectionActive else { return }
            // Native Markierung in dieser Nachricht gewinnt — nur sie bleibt.
            self.clearCrossSelection(except: changedView)
        }
        container.addSubview(label)
        chatHistoryScroll.addSubview(container)
        chatMessageViews.append((container, label, "error", [iconView], nil))
        layoutChatMessages()
        gentlyScrollChatHistory(toContentY: container.frame.minY)
    }

    /// V226 (#7e/#8): KI-Antwort als GERENDERTES Markdown — „die Antwort kommt
    /// mit einem Sprung, aber magisch eingeblendet": Kreismaske von oben links
    /// wachsend bis zur Ecke unten rechts, weicher langer Verlauf zur Transparenz.
    private func appendAIAnswer(_ markdown: String) {
        exitChatSelectionMode()
        let container = UIView()
        container.backgroundColor = .clear
        let mdView = MarkdownMessageView(markdown: markdown)
        mdView.defersContentLayout = isResizing
        mdView.onOpenLink = { url in
            UIApplication.shared.open(url)
        }
        mdView.onSelectionChange = { [weak self] in
            guard let self, !self.isApplyingCrossSelection, !self.isCrossChatSelectionActive else { return }
            self.resetCrossSelectionStateOnly()
        }
        container.addSubview(mdView)
        chatHistoryScroll.addSubview(container)
        chatMessageViews.append((container, nil, "assistant", [], mdView))
        layoutChatMessages()
        layoutIfNeeded()
        // V228 (#5b): Nach Ankunft NICHT springen — von der aktuellen Position
        // sanft zum Antwortanfang scrollen (lange Ease-In-Out-Animation).
        // Der Anfang der Antwort bleibt sichtbar.
        gentlyScrollChatHistory(toContentY: container.frame.minY)
        mdView.playReveal()
    }

    // MARK: - Textmarkierung im Chatverlauf (V238: Verlauf-weite Auswahl)

    /// Beendet jede aktive Textmarkierung im Verlauf (z. B. vor dem Anhängen
    /// einer neuen Nachricht oder beim Chatwechsel).
    private func exitChatSelectionMode() {
        clearCrossSelection()
        for entry in chatMessageViews {
            entry.label?.selectedTextRange = nil
            entry.markdown?.clearSelections()
            entry.markdown?.setSelectionMode(false)
        }
    }

    /// V238 (#1): Verlauf-weite Textauswahl (Ersatz für die alte
    /// „Fertig“-Auswahl nur innerhalb EINER Nachricht). Native UIKit-Auswahl
    /// ist strikt an eine UITextView gebunden und kann View-Grenzen nie
    /// überschreiten — deshalb läuft die Auswahl über alle Nachrichten:
    /// Halten+Ziehen setzt Start-/End-Offset im Gesamttext aller
    /// Block-TextViews, jede involvierte View zeigt ihren Anteil als echte
    /// native Auswahl, der Gesamttext landet in der Kopier-Leiste unten.
    /// Die `onSelectionChange`-Callbacks der Nachrichten sind im Cross-Modus
    /// stummgeschaltet (`isApplyingCrossSelection`), damit sie den Modus
    /// nicht versehentlich beenden.
    private func crossSelectionPointHasText(at point: CGPoint) -> Bool {
        for tv in crossMessageTextViews() {
            if tv.convert(tv.bounds, to: chatHistoryScroll).contains(point) { return true }
        }
        return false
    }

    @objc private func handleCrossChatSelection(_ gesture: UILongPressGestureRecognizer) {
        let clamped = crossClampPoint(gesture.location(in: chatHistoryScroll))
        switch gesture.state {
        case .began:
            guard let off = crossOffset(at: clamped) else { return }
            isCrossChatSelectionActive = true
            crossSelectionStartOffset = off
            crossSelectionEndOffset = off
            crossSelectionLastPoint = clamped
            setNativeSelectionGesturesEnabled(false) // V239 (#1): native Auswahl aus — s. Helfer.
            stopCrossAutoScroll()
            crossAutoScrollTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
                guard let self, self.isCrossChatSelectionActive,
                      let g = self.crossChatSelectionGesture else { return }
                self.crossAutoScrollStep(using: g)
            }
            globeSelectionHaptic()
            applyCrossSelection(start: off, end: off)
        case .changed:
            crossSelectionLastPoint = clamped
            guard let off = crossOffset(at: clamped) else { return }
            crossSelectionEndOffset = off
            applyCrossSelection(start: crossSelectionStartOffset, end: off)
        case .ended, .cancelled, .failed:
            // V240 (#2): EIN Abschluss für alle End-Zustände — die Geste endet
            // immer sauber (native Gesten wieder an, Timer aus, keine
            // hängenden deaktivierten Recognizer) und kopiert STILL
            // (kein Toast mehr — Nutzer-Vorgabe). Die Markierung bleibt
            // stehen, bis der Nutzer weg-tippt (crossClearTap).
            finishCrossSelection()
        default:
            break
        }
    }

    /// V240 (#2): Gemeinsamer Abschluss der Verlauf-Auswahl (s. Halter oben).
    private func finishCrossSelection() {
        stopCrossAutoScroll()
        setNativeSelectionGesturesEnabled(true)
        if isCrossChatSelectionActive,
           crossSelectionEndOffset != crossSelectionStartOffset,
           !crossSelectionCopiedText.isEmpty {
            UIPasteboard.general.string = crossSelectionCopiedText
        }
        isCrossChatSelectionActive = false
    }

    private func crossClampPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: max(chatHistoryScroll.bounds.minX, min(p.x, chatHistoryScroll.bounds.maxX)),
                y: max(chatHistoryScroll.bounds.minY, min(p.y, chatHistoryScroll.bounds.maxY)))
    }

    private func crossAutoScrollStep(using gesture: UILongPressGestureRecognizer) {
        let scroll = chatHistoryScroll
        let insetTop = scroll.contentInset.top, insetBottom = scroll.contentInset.bottom
        let point = gesture.location(in: scroll)
        let edge = 44.0
        let bandTop = scroll.contentOffset.y + insetTop
        let bandBottom = scroll.contentOffset.y + scroll.bounds.height - insetBottom
        var dy: CGFloat = 0
        if point.y < bandTop + edge { dy = -(bandTop + edge - point.y) * 0.35 - 2 }
        else if point.y > bandBottom - edge { dy = (point.y - (bandBottom - edge)) * 0.35 + 2 }
        guard dy != 0 else { return }
        let maxY = max(-insetTop, scroll.contentSize.height + insetBottom - scroll.bounds.height)
        let newY = max(-insetTop, min(maxY, scroll.contentOffset.y + dy))
        guard newY != scroll.contentOffset.y else { return }
        scroll.contentOffset.y = newY
        let clamped = crossClampPoint(gesture.location(in: scroll))
        if let off = crossOffset(at: clamped) {
            crossSelectionEndOffset = off
            applyCrossSelection(start: crossSelectionStartOffset, end: off)
        }
    }

    private func stopCrossAutoScroll() {
        crossAutoScrollTimer?.invalidate()
        crossAutoScrollTimer = nil
    }

    /// Alle Text-Views des Verlaufs in Lesereihenfolge (nur Text-Nachrichten;
    /// `user` ist die eigene Eingabe und nimmt an der Auswahl nicht teil).
    /// Markdown-Nachrichten liefern alle Block-TextViews.
    private func crossMessageTextViews() -> [UITextView] {
        chatMessageViews.flatMap { entry -> [UITextView] in
            guard entry.role != "user" else { return [] }
            if let label = entry.label { return [label] }
            return entry.markdown?.allTextViews ?? []
        }
    }

    private func crossTextLength(_ tv: UITextView) -> Int {
        (tv.text as NSString).length
    }

    /// Globaler Offset am Punkt (Scroll-Koordinaten): View finden, lokalen
    /// Punkt in Zeichen-Offset übersetzen, davorliegende Längen addieren.
    /// Punkt unterhalb der letzten View → Gesamtende. Alle Offsets sind
    /// UTF-16-Einheiten (NSString-Längen), konsistent zu `offset(from:to:)`.
    private func crossOffset(at point: CGPoint) -> Int? {
        let views = crossMessageTextViews()
        guard !views.isEmpty else { return nil }
        var base = 0
        for tv in views {
            let rect = tv.convert(tv.bounds, to: chatHistoryScroll)
            if point.y <= rect.maxY {
                let local = tv.convert(point, from: chatHistoryScroll)
                let clampedY = max(0, min(local.y, tv.bounds.height))
                let clampedX = max(0, min(local.x, tv.bounds.width))
                let pos = tv.closestPosition(to: CGPoint(x: clampedX, y: clampedY))
                let rel = pos.map { tv.offset(from: tv.beginningOfDocument, to: $0) } ?? 0
                return base + max(0, min(rel, crossTextLength(tv)))
            }
            base += crossTextLength(tv)
        }
        return views.reduce(0) { $0 + crossTextLength($1) }
    }

    private func applyCrossSelection(start rawStart: Int, end rawEnd: Int) {
        let views = crossMessageTextViews()
        let total = views.reduce(0) { $0 + crossTextLength($1) }
        let lo = max(0, min(rawStart, total)), hi = max(0, min(rawEnd, total))
        let selLo = min(lo, hi), selHi = max(lo, hi)
        isApplyingCrossSelection = true
        defer { isApplyingCrossSelection = false }
        var base = 0
        var parts: [String] = []
        for tv in views {
            let len = crossTextLength(tv)
            let segLo = max(selLo, base), segHi = min(selHi, base + len)
            if segHi > segLo {
                if let from = tv.position(from: tv.beginningOfDocument, offset: segLo - base),
                   let to = tv.position(from: tv.beginningOfDocument, offset: segHi - base) {
                    tv.selectedTextRange = tv.textRange(from: from, to: to)
                }
                parts.append((tv.text as NSString).substring(with: NSRange(location: segLo - base, length: segHi - segLo)))
            } else {
                tv.selectedTextRange = nil
            }
            base += len
        }
        crossSelectionCopiedText = parts.joined(separator: "\n")
    }

    private func clearCrossSelection(except keepView: UIView? = nil) {
        stopCrossAutoScroll()
        isCrossChatSelectionActive = false
        crossSelectionCopiedText = ""
        isApplyingCrossSelection = true
        for tv in crossMessageTextViews() where tv !== keepView {
            tv.selectedTextRange = nil
        }
        isApplyingCrossSelection = false
        setNativeSelectionGesturesEnabled(true) // V239 (#1)
    }

    /// V238 (#1): Der Nutzer hat NATIV in einer Markdown-Nachricht markiert —
    /// dessen Auswahl bleibt unangetastet, nur der Cross-Zustand (Kopiertext
    /// + Leiste) wird zurückgesetzt.
    private func resetCrossSelectionStateOnly() {
        stopCrossAutoScroll()
        isCrossChatSelectionActive = false
        crossSelectionCopiedText = ""
        setNativeSelectionGesturesEnabled(true) // V239 (#1): native Auswahl übernimmt.
    }

    @objc private func handleCrossSelectionClearTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        clearCrossSelection()
    }

    /// V239 (#1): Kern-Fix der Verlauf-Auswahl — die NATIVEN Gesten der
    /// TextViews (Lupe + Auswahl-Pan) und der Scroll-Pan kämpfen sonst gegen
    /// die gesetzten Ranges und es bleibt immer nur die eine Nachricht
    /// markiert. Während der Cross-Auswahl sind sie deaktiviert; die eigene
    /// Geste (Halter + Ziehen) steuert alle Ranges allein.
    private func setNativeSelectionGesturesEnabled(_ enabled: Bool) {
        if enabled {
            for r in crossDisabledRecognizers { r.isEnabled = true }
            crossDisabledRecognizers = []
            return
        }
        guard crossDisabledRecognizers.isEmpty else { return }
        for tv in crossMessageTextViews() {
            for r in tv.gestureRecognizers ?? [] {
                r.isEnabled = false
                crossDisabledRecognizers.append(r)
            }
        }
        // panGestureRecognizer ist non-optional (UIScrollView) — direkt setzen.
        chatHistoryScroll.panGestureRecognizer.isEnabled = false
        crossDisabledRecognizers.append(chatHistoryScroll.panGestureRecognizer)
    }

    // MARK: - Image Viewer
    /// V238 (#1): Bild anklicken (Anhang oder Nachricht) → Großansicht mit
    /// abgedunkeltem Hintergrund; erneuter Klick schließt und lässt das Bild
    /// auf seine Position zurückrutschen.
    @objc private func chatImageTapped(_ gesture: UITapGestureRecognizer) {
        guard let iv = gesture.view as? UIImageView else { return }
        presentChatImageViewer(from: iv)
    }

    private func presentChatImageViewer(from sourceView: UIImageView) {
        guard chatImageViewerView == nil, sourceView.window != nil,
              let image = sourceView.image else { return }
        chatImageViewerSourceView = sourceView
        let viewer = UIView(frame: bounds)
        viewer.backgroundColor = UIColor.black.withAlphaComponent(0.88)
        viewer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let imgView = UIImageView(image: image)
        imgView.contentMode = .scaleAspectFit
        imgView.isUserInteractionEnabled = true
        viewer.addSubview(imgView)
        addSubview(viewer)
        bringSubviewToFront(viewer)
        chatImageViewerView = viewer
        let startRect = sourceView.convert(sourceView.bounds, to: viewer)
        let avail = viewer.bounds.insetBy(dx: 16, dy: 16)
        let aspect = (image.size.height > 0 && image.size.width > 0)
            ? image.size.width / image.size.height : 1
        var fitSize = avail.size
        if avail.size.width / avail.size.height > aspect {
            fitSize.width = avail.size.height * aspect
        } else {
            fitSize.height = avail.size.width / aspect
        }
        let fit = CGRect(x: avail.minX + (avail.width - fitSize.width) * 0.5,
                         y: avail.minY + (avail.height - fitSize.height) * 0.5,
                         width: fitSize.width, height: fitSize.height)
        imgView.frame = startRect
        viewer.alpha = 0
        UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseOut]) {
            viewer.alpha = 1
            imgView.frame = fit
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissChatImageViewer))
        viewer.addGestureRecognizer(tap)
        globeSelectionHaptic()
    }

    @objc private func dismissChatImageViewer() {
        guard let viewer = chatImageViewerView, let source = chatImageViewerSourceView,
              source.window != nil else {
            chatImageViewerView?.removeFromSuperview()
            chatImageViewerView = nil
            chatImageViewerSourceView = nil
            return
        }
        let targetRect = source.convert(source.bounds, to: viewer)
        let imgView = viewer.subviews.compactMap { $0 as? UIImageView }.first
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut], animations: {
            viewer.alpha = 0
            imgView?.frame = targetRect
        }, completion: { _ in
            viewer.removeFromSuperview()
        })
        chatImageViewerView = nil
        chatImageViewerSourceView = nil
        globeSelectionHaptic()
    }

    /// V239 (#1): view-basierte Standard-Generatoren — auf dem iPad wirkungslos
    /// (keine Taptic Engine; ohne Punkt kein Pencil-Routing; vom Nutzer
    /// bestätigt: „keine Sache hat haptisches Feedback“).
    /// V240 (#1): EINZIGER Kanal = UICanvasFeedbackGenerator (iOS 17.5+) MIT
    /// Interaktionspunkt (WWDC24: View + Punkt = Kontext fürs Routing zum
    /// Pencil Pro). Feuert nur im frischen Pencil-Kontext — Finger-Taps
    /// bleiben wie gehabt still (Pencil buzzed nur bei Pencil-Kontakt).
    private func globeSelectionHaptic() {
        guard #available(iOS 17.5, *),
              let gen = globeCanvasFeedback as? UICanvasFeedbackGenerator,
              CACurrentMediaTime() - globeLastPencilAt < 1.5 else { return }
        gen.prepare()
        gen.alignmentOccurred(at: globeLastPencilPoint)
    }

    private func globeImpactHaptic() {
        globeImpactHaptic(in: self)
    }

    private func globeImpactHaptic(in view: UIView) {
        guard #available(iOS 17.5, *),
              let gen = globeCanvasFeedback as? UICanvasFeedbackGenerator,
              CACurrentMediaTime() - globeLastPencilAt < 1.5 else { return }
        let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: self)
        gen.prepare()
        gen.pathCompleted(at: center)
    }

    private func removeChatMessage(_ label: UITextView) {
        exitChatSelectionMode()
        guard let idx = chatMessageViews.firstIndex(where: { $0.label === label }) else { return }
        chatMeasuredHeights.removeValue(forKey: ObjectIdentifier(chatMessageViews[idx].container))
        chatMessageViews[idx].container.removeFromSuperview()
        chatMessageViews.remove(at: idx)
        layoutChatMessages()
    }

    // MARK: - V229 (#4): Freie Textmarkierung im Chatverlauf
    //
    // KEIN Long-Press-Aktionsmenü mehr („Nachricht markieren" ist entfernt).
    // Die Nachrichten-TextViews (`ChatSelectableTextView`, blauer Tint) sind
    // frei selektierbar: Der Nutzer markiert mit dem blauen Cursor selbst,
    // was er kopieren will — im gesamten Verlauf, ohne Aktionsmenü.

    // V228 (#5i): Der mittlere Fehler-Frame (`showChatError`) ist entfernt —
    // Fehler stehen nur noch als Eintrag im Chatverlauf (weiß + Warnsymbol).
    // Das Overlay bleibt als unsichtbarer Platzhalter im Layout liegen.

    @objc private func chatErrorTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.chatErrorOverlay.alpha = 0
        } completion: { _ in
            self.chatErrorOverlay.isHidden = true
        }
    }

    /// V225 (#6i): 3 animierte Punkte + überblendender Status-Text an der KI-Position.
    private func showTypingIndicator() {
        chatTypingView.isHidden = false
        chatTypingStatusLabel.text = "Verbindung zum Server wird hergestellt"
        chatTypingDotIndex = 0
        updateTypingDots()
        chatTypingDotTimer?.invalidate()
        chatTypingDotTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) {
            [weak self] _ in
            guard let self else { return }
            self.chatTypingDotIndex = (self.chatTypingDotIndex + 1) % 6
            self.updateTypingDots()
        }
        chatTypingPhaseTimer?.invalidate()
        chatTypingPhaseTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) {
            [weak self] _ in
            guard let self, !self.chatTypingView.isHidden else { return }
            UIView.transition(with: self.chatTypingStatusLabel, duration: 0.32,
                              options: .transitionCrossDissolve) {
                self.chatTypingStatusLabel.text = "Antwort wird generiert"
            }
        }
        layoutChatMessages()
    }

    private func updateTypingDots() {
        let dots = chatTypingDots.subviews
        for (i, dot) in dots.enumerated() {
            let phase = chatTypingDotIndex % 3
            let isLit = (i == phase) || (chatTypingDotIndex >= 3 && i <= chatTypingDotIndex - 3)
            dot.backgroundColor = UIColor.white.withAlphaComponent(isLit ? 0.92 : 0.35)
        }
    }

    private func hideTypingIndicator() {
        chatTypingDotTimer?.invalidate()
        chatTypingDotTimer = nil
        chatTypingPhaseTimer?.invalidate()
        chatTypingPhaseTimer = nil
        chatTypingView.isHidden = true
        layoutChatMessages()
    }

    /// V225 (#6c): User-Blasen rechts (grau, maximal abgerundet = Radius = Höhe/2),
    /// KI-Nachrichten links als reiner Text, seitlich 8+12 pt Abstand.
    private func layoutChatMessages() {
        let scrollW = chatHistoryScroll.bounds.width
        guard scrollW > 1 else { return }
        // V234 (#3a): Während der Resize-Geste läuft nur das billige Chrome-/
        // Frame-Layout in `layoutSubviews`. Das Neuvermessen des ganzen
        // Verlaufs (v. a. `layoutBlocks` je Markdown-Antwort) wird einmalig
        // am Gestenende nachgeholt — sonst ruckelt das Fenster bei langen
        // Verläufen hinterher.
        guard !isResizing else { return }
        // V231 (#5c): Breite auf ganze Punkte quantisieren — beim Ziehen des
        // Fensters bleibt die Layout-Breite dann pro Schritt stabil und die
        // Höhen-Caches (Text-Messung + Markdown) treffen, statt pro Frame
        // jede Nachricht neu zu vermessen (Resize-Ruckeln).
        // V233 (#2): Zusätzlich in 4-pt-Schritten quantisieren — beim Ziehen
        // wird dadurch nur bei jedem Bucket-Wechsel neu vermessen (vorher:
        // pro Punkt/Frame der GANZE Verlauf inkl. `layoutBlocks` je Block).
        // Der Quer-Versatz ≤3 pt ist unsichtbar; die Nutzer-Blasen hängen
        // weiterhin an der echten Scroll-Breite.
        let w = max(4, floor(floor(max(1, scrollW - 16)) / 4) * 4)
        var y: CGFloat = 8
        for entry in chatMessageViews {
            // V226 (#7e): gerenderte Markdown-Antworten (Blöcke + Tabellen + Mathe).
            if let md = entry.markdown {
                let mh = md.preferredHeight(for: w) + 10
                entry.container.frame = CGRect(x: 8, y: y, width: w, height: mh)
                md.frame = CGRect(x: 0, y: 5, width: w, height: max(1, mh - 10))
                y += mh + 8
                continue
            }
            guard let label = entry.label else { continue }
            let isUser = entry.role == "user"
            let maxBubbleW = floor(w * 0.82)
            // V226 (#7f): Bild-Vorschauen über dem Text in der Nutzer-Blase.
            let thumbsH: CGFloat = entry.images.isEmpty ? 0 : 52 + 8
            // V231 (#5c): Messung nur bei Breitenwechsel (Cache je Container).
            let basisW = isUser ? maxBubbleW - 24 : w
            let cacheKey = ObjectIdentifier(entry.container)
            let size: CGSize
            if let hit = chatMeasuredHeights[cacheKey], hit.width == basisW {
                size = hit.size
            } else {
                size = label.sizeThatFits(
                    CGSize(width: basisW, height: .greatestFiniteMagnitude))
                chatMeasuredHeights[cacheKey] = (width: basisW, size: size)
            }
            if isUser {
                let bubbleW = min(maxBubbleW, ceil(size.width) + 24)
                let h = ceil(size.height) + 18 + thumbsH
                entry.container.frame = CGRect(x: scrollW - 8 - bubbleW, y: y,
                                               width: bubbleW, height: h)
                // V229 (#4): Normale, moderate Rundung wie einzeilige Blasen —
                // KEINE Kapsel-Rundung (h/2 wirkte bei mehrzeiligen
                // Nachrichten extrem stark abgerundet).
                entry.container.layer.cornerRadius = 12
                label.frame = CGRect(x: 12, y: 9 + thumbsH,
                                     width: bubbleW - 24, height: h - 18 - thumbsH)
                var tx: CGFloat = 12
                for iv in entry.images {
                    iv.frame = CGRect(x: tx, y: 9, width: 52, height: 52)
                    tx += 52 + 6
                }
                y += h + 8
            } else if entry.role == "error" {
                // V227 (#8): Fehler-Eintrag unten im Verlauf (eigene rote Bubble).
                // V228 (#5i): Warnsymbol LINKS im Eintrag (erstes imageView),
                // Text daneben in Weiß.
                let iconW: CGFloat = entry.images.isEmpty ? 0 : 28
                let bubbleW = min(w, ceil(size.width) + 24 + iconW)
                let h = ceil(size.height) + 18
                entry.container.frame = CGRect(x: 8, y: y, width: bubbleW, height: h)
                entry.container.layer.cornerRadius = 10
                if let icon = entry.images.first {
                    icon.frame = CGRect(x: 10, y: round((h - 20) * 0.5), width: 20, height: 20)
                }
                label.frame = CGRect(x: 12 + iconW, y: 9, width: bubbleW - 24 - iconW, height: h - 18)
                y += h + 8
            } else {
                let h = ceil(size.height) + 10
                entry.container.frame = CGRect(x: 8, y: y, width: w, height: h)
                entry.container.layer.cornerRadius = 0
                label.frame = CGRect(x: 0, y: 5, width: w, height: h - 10)
                y += h + 8
            }
        }
        // V225 (#6i): Typing-Indikator an der KI-Position (links) unter der letzten Zeile.
        if !chatTypingView.isHidden {
            let ty = y
            let dotsW: CGFloat = 25
            chatTypingView.frame = CGRect(x: 8, y: ty, width: w, height: 24)
            chatTypingDots.frame = CGRect(x: 0, y: 10, width: dotsW, height: 5)
            chatTypingStatusLabel.frame = CGRect(x: dotsW + 10, y: 4,
                                                 width: max(40, w - dotsW - 10), height: 16)
            y += 24 + 8
        }
        // V228 (#5c): Scroll-Reichweite nach unten großzügig machen — die
        // Antwort muss sich vollständig bis in den sichtbaren Bereich
        // hochscrollen lassen (Post-Antwort-Erreichbarkeit). Vorher war die
        // contentSize unten zu knapp: Weiterscrollen klebte am Limit und
        // sprang zurück („Hochspringen beim Weiterscrollen").
        let bottomPad = max(8, chatHistoryScroll.bounds.height * 0.5)
        chatHistoryScroll.contentSize = CGSize(width: scrollW, height: max(y + 8 + bottomPad, 1))
    }

    // V226 (#8): Der Typewriter (7e/7g) ist durch den magischen Kreis-Reveal
    // (MarkdownMessageView.playReveal) ersetzt — die Antwort ist mit einem
    // Sprung da und wird maskiert eingeblendet.

    /// 7b/7d/7f/7g: Senden-Knopf, Sync-Status, Countdown, Tageslimit.
    /// V227 (#8): Läuft NUR auf der KI-Chat-Seite — in Web/YouTube blieb der
    /// Senden-Knopf + Limit-Balken sonst sichtbar (Modus-Leck über `showDetail`).
    private func refreshChatChrome() {
        let service = AIChatService.shared
        // V225 (#6d): Sync-Label bleibt WEG (nie sichtbar).
        chatSyncLabel.isHidden = true
        let chatActive = isChatDetailActive && detailVisible && !chatInputTextView.isHidden
        guard chatActive else {
            chatSendButton.isHidden = true
            chatRateLabel.isHidden = true
            chatDailyBarBack.isHidden = true
            chatDailyLabel.isHidden = true
            return
        }
        // 7b: Senden nur bei ≥1 Zeichen (und nicht während der Antwort / Sperre).
        // V225 (#6f): „Send-Button immer sichtbar, nicht klickbar = grau/abgedunkelt".
        let text = chatInputTextView.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasText = !text.isEmpty
        let now = Date()
        let minuteBlocked = service.minuteBlockedUntil
        let dayBlocked = service.dayBlockedUntil
        chatSendButton.isHidden = false
        let sendEnabled = hasText && !chatSendInFlight
            && (minuteBlocked ?? .distantPast) <= now
            && (dayBlocked ?? .distantPast) <= now
        chatSendButton.isEnabled = sendEnabled
        chatSendButton.alpha = sendEnabled ? 1 : 0.45
        // V227 (#8): Limit-Texte ersetzen den Balken.
        //  • Minute: „Du kannst wieder schreiben in 12 Sekunden." (Countdown)
        //  • Tag: „Du hast dein tägliches Limit aufgebraucht! Wird zurückgesetzt
        //    in …" mit Stunden + Minuten (bzw. nur Minuten).
        if let dayBlocked, dayBlocked > now {
            chatRateLabel.isHidden = false
            chatRateLabel.text = "Du hast dein tägliches Limit aufgebraucht! Wird zurückgesetzt in \(Self.limitCountdownText(until: dayBlocked, now: now))"
            ensureCountdownTimer()
        } else if let minuteBlocked, minuteBlocked > now {
            chatRateLabel.isHidden = false
            let secs = max(0, Int(ceil(minuteBlocked.timeIntervalSinceNow)))
            chatRateLabel.text = "Du kannst wieder schreiben in \(secs) Sekunden."
            ensureCountdownTimer()
        } else {
            chatRateLabel.isHidden = true
        }
        // 7g: Tageslimit-Balken + „Nutzungslimit: X % übrig".
        // V225 (#6e): „Nutzungs-Balken erst wenn synchronisiert".
        // V227 (#8): Ohne echte Tagesdaten kein geratenes „100,0 %" — der Balken
        // erscheint erst, wenn Tages-Header ausgewertet wurden.
        let synced = service.isSynced
        let showDailyBar = synced && service.hasDayLimitData && chatRateLabel.isHidden
        chatDailyBarBack.isHidden = !showDailyBar
        chatDailyLabel.isHidden = !showDailyBar
        chatDayFraction = CGFloat(service.dayRemainingFraction)
        chatDailyLabel.text = "Nutzungslimit: \(service.dayRemainingPercent) % übrig" // V239 (#1): ganze % ohne Komma.
        setNeedsLayout()
    }

    /// „2 Std. 14 Min." / „14 Min." — Stunden+Minuten (Minuten allein unter 1 Std.).
    private static func limitCountdownText(until date: Date, now: Date) -> String {
        let totalMinutes = max(0, Int(ceil(date.timeIntervalSince(now) / 60.0)))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return "\(hours) Std. \(minutes) Min."
        }
        return "\(minutes) Min."
    }

    private func ensureCountdownTimer() {
        guard chatCountdownTimer == nil else { return }
        chatCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) {
            [weak self] _ in
            guard let self else { return }
            let now = Date()
            let service = AIChatService.shared
            if (service.minuteBlockedUntil ?? .distantPast) <= now
                && (service.dayBlockedUntil ?? .distantPast) <= now {
                self.chatCountdownTimer?.invalidate()
                self.chatCountdownTimer = nil
            }
            self.refreshChatChrome()
        }
    }

    // V216 (G3): öffentliche API für die Lasso-„KI-Assistent"-Aktion.

    /// Zeigt den KI-Assistenten (Detail + Chat-Box).
    func showAIAssistant() {
        showDetail(title: "KI-Assistent")
    }

    /// Hängt ein Bild an den KI-Chat an (Größen-Animation + Abschluss-Badge).
    func attachChatImage(_ image: UIImage) {
        if !detailVisible {
            showDetail(title: "KI-Assistent")
        }
        // kurze Verzögerung, damit der Detail-Screen steht
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.chatAttachments.append(image)
            self.refreshChatAttachments()
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    @objc private func chatSidebarDimTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        // V232 (#3): Klick rechts außerhalb der geöffneten Seitenleiste
        // schließt sie (Dim-Bereich). Ersetzt die V223-Entscheidung, nach der
        // nur der Zurück-Knopf schließen durfte.
        closeChatSidebar(animated: true)
    }

    @objc private func browserHideBarTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        // V218 (#9): Pfeil-nach-oben blendet die Link-Zeile aus (mehr Platz).
        browserBarHidden = true
        browserAddressField.resignFirstResponder()
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    @objc private func browserShowBarTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        // V218 (#9): Pfeil-nach-unten mittig oben blendet die Link-Zeile wieder ein.
        browserBarHidden = false
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    // V221 (#6): „Pfeil-nach-oben mittig über Video (Klick → Ränder direkt ans Video,
    // oben eingeklappt mit Pfeil-nach-unten)".
    @objc private func videoCollapseTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        guard !videoCollapsed else { return }
        // V222 (#4c): „Klick auf den Knopf: Fenster bitte nicht verkleinern, sondern
        // das Video wachsen lassen bis an die Ränder." — das FENSTER bleibt wie es
        // ist; nur das Layout klappt um (Player füllt dann 0,0,w,h).
        videoCollapsed = true
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    @objc private func videoExpandTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        guard videoCollapsed else { return }
        videoCollapsed = false
        // V222 (#4c): Keine Fenster-Geometrie mehr — nur das Layout zurückschalten.
        let target = frame
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.frame = target
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    @objc private func chatMenuTapped() {
        // V223 (#8): „dieser Hamburger Knopf … ein Knopf zum Umschalten, also zum
        // Anzeigen und Verbergen, soll es nicht geben" + „wenn man den Knopf mehrmals
        // schnell hintereinander drückt, dann rutscht die Sidebar immer mehr nach
        // rechts" — der Knopf ÖFFNET nur (kein Toggle, spamfest), und bei offener
        // Sidebar verschwindet er komplett. Schließen = NUR der Zurück-Knopf.
        guard !chatSidebarVisible else { return }
        globeImpactHaptic()
        chatSidebarVisible = true
        // V229 (#4): Liste aus dem Store neu aufbauen (inkl. Markierung).
        refreshChatSidebarRows()
        applyChatSidebarState(animated: true)
    }

    // MARK: - V229 (#4): Chat-System der Seitenleiste

    /// Nächster ViewController in der Responder-Kette (für Apple-Dialoge).
    private func owningViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
        }
        return window?.rootViewController
    }

    /// Baut die Zeilen aus dem `AIChatStore` neu (Reihenfolge: zuletzt benutzt
    /// oben). Der aktive Chat ist grau markiert und nicht erneut anklickbar.
    private func refreshChatSidebarRows() {
        AIChatStore.shared.loadIfNeeded()
        for row in chatSidebarRows {
            chatSidebarBaseWhite.removeValue(forKey: row)
            if chatSidebarHoverButton === row { chatSidebarHoverButton = nil }
            if chatSidebarPressedButton === row { chatSidebarPressedButton = nil }
            row.removeFromSuperview()
        }
        chatSidebarRows.removeAll()
        for stored in AIChatStore.shared.chats {
            let row = UIButton(type: .system)
            row.layer.cornerRadius = 0 // alles eckig
            row.setTitle(stored.title, for: .normal)
            row.titleLabel?.font = AppTheme.futuraMedium(13.5)
            row.titleLabel?.lineBreakMode = .byTruncatingTail
            row.contentHorizontalAlignment = .left
            row.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
            row.tag = chatSidebarRows.count
            row.accessibilityIdentifier = stored.id.uuidString
            let isActive = stored.id == activeChatID
            row.backgroundColor = UIColor.white.withAlphaComponent(isActive ? 0.30 : 0.16)
            row.setTitleColor(UIColor.white.withAlphaComponent(isActive ? 1 : 0.92), for: .normal)
            row.setTitleColor(.white, for: .highlighted)
            // V232 (#3): Aktive Zeile bleibt aktiviert (sonst feuert die
            // Kontextmenü-Interaktion nie → kein Gedrückt-Halten zum
            // Umbenennen des aktuellen Chats). Der Tap auf den bereits
            // aktiven Chat schließt nur die Sidebar (s. chatSidebarRowTapped).
            row.isEnabled = true
            // V231 (#5b): Hover rosa / Gedrückt grau (nur aktive Zeilen animieren).
            // V233 (#2): Weiß mit Alpha (0.30 aktiv / 0.16 inaktiv) wie die
            // Zeilen-Grundfarbe oben — `baseWhite: 0.16/0.30` machte die
            // Zeilen deckend dunkelgrau statt transluzent hell.
            decorateSidebarButton(row, baseWhite: 1, baseAlpha: isActive ? 0.30 : 0.16)
            row.addTarget(self, action: #selector(chatSidebarRowTapped(_:)), for: .touchUpInside)
            // V230 (#5): Kontextmenü statt Aktionsblatt — die Vorschau ist die
            // Zeile selbst (nur der Chatname, wie in der Liste gekürzt), nicht
            // mehr ein Blatt mit der kompletten ersten Nachricht als Titel.
            row.addInteraction(UIContextMenuInteraction(delegate: self))
            chatSidebarScroll.addSubview(row)
            chatSidebarRows.append(row)
        }
        layoutChatSidebarRows()
    }

    private func layoutChatSidebarRows() {
        let rowH: CGFloat = 38
        let gap: CGFloat = 6
        let pad: CGFloat = 10
        let w = max(60, chatSidebarScroll.bounds.width - pad * 2)
        // V230 (#5): Zeilen starten UNTER dem Scroll-Kopf (Neuer Chat/Trennlinie/
        // „Ältere Chats" bis y=80) — der Kopf scrollt mit.
        var y: CGFloat = 88
        for row in chatSidebarRows {
            row.frame = CGRect(x: pad, y: y, width: w, height: rowH)
            y += rowH + gap
        }
        chatSidebarScroll.contentSize = CGSize(
            width: chatSidebarScroll.bounds.width, height: max(1, y + 4))
    }

    // MARK: - Sidebar-Button-Schattierung (V231 #5b)

    /// „Alle Buttons in der KI-Seitenleiste mit Hover-/Klick-Animationen
    /// (rosa/grau)" — Hover = rosa, Gedrückt = heller grau, weich animiert.
    /// Basis-Farbe je Button (active/fokussiert heller) im Dictionary.
    private func decorateSidebarButton(_ btn: UIButton, baseWhite: CGFloat, baseAlpha: CGFloat = 1) {
        let alreadyDecorated = chatSidebarBaseWhite[btn] != nil
        chatSidebarBaseWhite[btn] = (white: baseWhite, alpha: baseAlpha)
        btn.backgroundColor = UIColor(white: baseWhite, alpha: baseAlpha)
        btn.setBackgroundImage(nil, for: .highlighted)
        if !alreadyDecorated {
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(sidebarButtonHoverChanged(_:)))
            btn.addGestureRecognizer(hover)
            btn.addTarget(self, action: #selector(sidebarButtonPressed(_:)), for: .touchDown)
            btn.addTarget(self, action: #selector(sidebarButtonReleased(_:)),
                          for: [.touchUpInside, .touchUpOutside, .touchCancel])
        }
        refreshSidebarButtonShade(btn)
    }

    @objc private func sidebarButtonHoverChanged(_ g: UIHoverGestureRecognizer) {
        guard let btn = g.view as? UIButton else { return }
        switch g.state {
        case .began:
            chatSidebarHoverButton = btn
        case .ended, .cancelled, .failed:
            if chatSidebarHoverButton === btn { chatSidebarHoverButton = nil }
        default:
            break
        }
        refreshSidebarButtonShade(btn)
    }

    @objc private func sidebarButtonPressed(_ btn: UIButton) {
        globeSelectionHaptic()
        chatSidebarPressedButton = btn
        refreshSidebarButtonShade(btn)
    }

    @objc private func sidebarButtonReleased(_ btn: UIButton) {
        if chatSidebarPressedButton === btn { chatSidebarPressedButton = nil }
        refreshSidebarButtonShade(btn)
    }

    private func refreshSidebarButtonShade(_ btn: UIButton) {
        guard let base = chatSidebarBaseWhite[btn] else { return }
        let isPressed = btn.isEnabled && chatSidebarPressedButton === btn
        let isHovering = btn.isEnabled && chatSidebarHoverButton === btn
        let color: UIColor
        if isPressed {
            // V232 (#3): Gedrückt = deutlich grauer (statt leicht heller).
            color = UIColor(white: min(0.92, base.white + 0.34), alpha: max(base.alpha, 0.42))
        } else if isHovering {
            // V232 (#3): Hover = nur ganz leicht grauer (statt rosa).
            color = UIColor(white: min(0.88, base.white + 0.08), alpha: max(base.alpha, 0.30))
        } else {
            color = UIColor(white: base.white, alpha: base.alpha)
        }
        // V234 (#3c): Gedrückt muss SOFORT sichtbar sein — eine 0,16-s-Animation
        // ließ kurze Taps ohne Rückmeldung wirken. Hover/Deselect bleiben weich.
        if isPressed {
            UIView.performWithoutAnimation {
                btn.backgroundColor = color
            }
        } else {
            UIView.animate(withDuration: isHovering ? 0.08 : 0.12, delay: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                btn.backgroundColor = color
            }
        }
    }

    @objc private func chatSidebarRowTapped(_ sender: UIButton) {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        // V230 (#5): Tippen direkt nach der Anzeige des Kontextmenüs ignorieren
        // (Loslassen des langen Drucks darf den Chat nicht versehentlich öffnen).
        if CACurrentMediaTime() - chatContextMenuEndedAt < 1.2 { return }
        guard let idStr = sender.accessibilityIdentifier,
              let id = UUID(uuidString: idStr),
              let stored = AIChatStore.shared.chat(withID: id) else { return }
        // V232 (#3): Bereits aktiver Chat — nur die Sidebar schließen, nicht
        // neu laden (der Verlauf bleibt unverändert stehen).
        if id == activeChatID {
            closeChatSidebar(animated: true)
            return
        }
        // V229 (#4): anderen Verlauf laden und Sidebar schließen.
        loadStoredChat(stored)
        closeChatSidebar(animated: true)
    }

    @objc private func chatSidebarNewChatTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeImpactHaptic()
        // V229 (#4): Seitenleiste schließen + neuen (leeren) Chat beginnen.
        // Der Store-Eintrag entsteht beim ersten Senden (`ensureActiveChat`).
        startNewChat()
        closeChatSidebar(animated: true)
    }

    @objc private func chatSidebarSettingsTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        // V229 (#4): Einstellungen-Knopf unten → KI-Anbieter-Einstellungen.
        closeChatSidebar(animated: true)
        onOpenAISettings?()
    }

    /// Leert den Verlauf und beginnt einen neuen Chat.
    private func startNewChat() {
        exitChatSelectionMode()
        chatMeasuredHeights.removeAll()
        activeChatID = nil
        chatHistory = []
        for entry in chatMessageViews {
            entry.container.removeFromSuperview()
        }
        chatMessageViews.removeAll()
        chatInputTextView.text = ""
        chatInputH = 30
        chatAttachments.removeAll()
        refreshChatAttachments()
        hideTypingIndicator()
        layoutChatMessages()
        chatHistoryScroll.setContentOffset(.zero, animated: false)
        refreshChatChrome()
    }

    /// Stellt sicher, dass ein Store-Eintrag für den aktuellen Chat existiert.
    private func ensureActiveChat() {
        if activeChatID == nil || AIChatStore.shared.chat(withID: activeChatID!) == nil {
            let created = AIChatStore.shared.createChat()
            activeChatID = created.id
        }
    }

    /// Persistiert den aktuellen Verlauf (nach Senden/Antwort/Fehler).
    private func saveCurrentChat() {
        ensureActiveChat()
        guard let id = activeChatID else { return }
        AIChatStore.shared.update(id: id, messages: chatHistory)
    }

    /// Baut einen gespeicherten Verlauf in der Ansicht neu auf.
    private func loadStoredChat(_ stored: StoredAIChat) {
        exitChatSelectionMode()
        chatMeasuredHeights.removeAll()
        activeChatID = stored.id
        chatHistory = stored.messages
        for entry in chatMessageViews {
            entry.container.removeFromSuperview()
        }
        chatMessageViews.removeAll()
        for message in stored.messages {
            switch message.role {
            case "user":
                let container = UIView()
                container.backgroundColor = UIColor.white.withAlphaComponent(0.14)
                container.layer.cornerCurve = .continuous
                let label = ChatSelectableTextView()
                label.font = UIFont.systemFont(ofSize: 16)
                label.textColor = .white
                label.text = message.content
                label.onSelectionChange = { [weak self] changedView in
            guard let self, !self.isApplyingCrossSelection, !self.isCrossChatSelectionActive else { return }
            // Native Markierung in dieser Nachricht gewinnt — nur sie bleibt.
            self.clearCrossSelection(except: changedView)
        }
                container.addSubview(label)
                var imageViews: [UIImageView] = []
                for data in message.images {
                    guard let img = UIImage(data: data) else { continue }
                    let iv = UIImageView(image: img)
                    iv.contentMode = .scaleAspectFill
                    iv.clipsToBounds = true
                    iv.layer.cornerRadius = 8
                    // V239 (#1): Auch gespeicherte Chat-Bilder antippen →
                    // Großansicht (fehlte im Lade-Pfad; nur frisch gesendete
                    // Bilder hatten den Tap).
                    iv.isUserInteractionEnabled = true
                    iv.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(chatImageTapped(_:))))
                    container.addSubview(iv)
                    imageViews.append(iv)
                }
                chatHistoryScroll.addSubview(container)
                chatMessageViews.append((container, label, "user", imageViews, nil))
            case "assistant":
                let container = UIView()
                container.backgroundColor = .clear
                container.layer.cornerRadius = 10
                container.layer.cornerCurve = .continuous
                let mdView = MarkdownMessageView(markdown: message.content)
                mdView.defersContentLayout = isResizing
                mdView.onSelectionChange = { [weak self] in
            guard let self, !self.isApplyingCrossSelection, !self.isCrossChatSelectionActive else { return }
            self.resetCrossSelectionStateOnly()
        }
                container.addSubview(mdView)
                chatHistoryScroll.addSubview(container)
                chatMessageViews.append((container, nil, "assistant", [], mdView))
            default:
                // System-Hinweise (z. B. Fehler-Kontext) bleiben nur im
                // Service-Verlauf, ohne eigene Anzeige-Zeile.
                break
            }
        }
        layoutChatMessages()
        // Ans Ende des Verlaufs (jüngste Nachrichten zuerst sichtbar).
        let maxY = max(0, chatHistoryScroll.contentSize.height - chatHistoryScroll.bounds.height)
        chatHistoryScroll.setContentOffset(CGPoint(x: 0, y: maxY), animated: false)
        // V232 (#3): Beim Öffnen eines Chats KEINE Einblend-Animation und kein
        // Reveal — die kommen nur bei frisch generierten Antworten
        // (`appendAIAnswer`). Der Verlauf erscheint sofort statisch.
        chatHistoryScroll.alpha = 1
        refreshChatChrome()
    }

    /// Zeitpunkt der letzten Kontextmenü-Anzeige — schützt davor, dass das
    /// Loslassen des langen Drucks die Zeile versehentlich antippt (V230 #5).
    private var chatContextMenuEndedAt: CFTimeInterval = -1

    // V230 (#5): Gedrückthalten öffnet ein Kontextmenü an der Zeile (Vorschau =
    // Zeilen-Snapshot mit nur dem Chatnamen). Ersetzt das Aktionsblatt, dessen
    // Titel die (gekappte) komplette erste Nachricht zeigte.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let row = interaction.view as? UIButton,
              let idStr = row.accessibilityIdentifier,
              let id = UUID(uuidString: idStr),
              let stored = AIChatStore.shared.chat(withID: id) else { return nil }
        return UIContextMenuConfiguration(identifier: idStr as NSString, previewProvider: nil) { [weak self] _ in
            guard let self else { return UIMenu() }
            let rename = UIAction(title: "Umbenennen", image: UIImage(systemName: "pencil")) { _ in
                guard let host = self.owningViewController() else { return }
                self.renameChat(id: id, currentTitle: stored.title, host: host)
            }
            let del = UIAction(title: "Löschen", image: UIImage(systemName: "trash"),
                               attributes: .destructive) { _ in
                guard let host = self.owningViewController() else { return }
                self.confirmDeleteChat(id: id, title: stored.title, host: host)
            }
            return UIMenu(children: [rename, del])
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        chatContextMenuEndedAt = CACurrentMediaTime()
    }

    /// Umbenennen per Apple-Texteingabefenster.
    private func renameChat(id: UUID, currentTitle: String, host: UIViewController) {
        let alert = UIAlertController(title: "Chat umbenennen", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = currentTitle
            field.placeholder = "Name"
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self] _ in
            guard let self, let text = alert.textFields?.first?.text else { return }
            AIChatStore.shared.rename(id: id, title: text)
            self.refreshChatSidebarRows()
        })
        host.present(alert, animated: true)
    }

    /// Löschen mit Apple-Bestätigung; das Löschen selbst ist animiert.
    private func confirmDeleteChat(id: UUID, title: String, host: UIViewController) {
        let alert = UIAlertController(
            title: "Chat löschen?",
            message: "„\(title)\" wird endgültig gelöscht.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            let wasActive = id == self.activeChatID
            if wasActive {
                // Aktiver Chat gelöscht → frisch beginnen (Anzeige leeren).
                self.startNewChat()
            }
            self.animateDeleteChatRow(id: id)
            AIChatStore.shared.delete(id: id)
        })
        host.present(alert, animated: true)
    }

    /// Animiertes Entfernen der Zeile aus der Liste (schrumpfen + nachrücken).
    private func animateDeleteChatRow(id: UUID) {
        guard let row = chatSidebarRows.first(where: { $0.accessibilityIdentifier == id.uuidString }) else {
            refreshChatSidebarRows()
            return
        }
        let rowH = row.bounds.height
        chatSidebarRows.removeAll { $0 === row }
        UIView.animate(withDuration: 0.3, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            row.alpha = 0
            row.frame = CGRect(x: row.frame.origin.x, y: row.frame.origin.y,
                               width: row.frame.width, height: 0)
            for other in self.chatSidebarRows where other.frame.minY > row.frame.minY {
                other.frame.origin.y -= rowH + 6
            }
        } completion: { _ in
            row.removeFromSuperview()
            self.layoutChatSidebarRows()
        }
    }

    @objc private func chatSidebarCloseTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        closeChatSidebar(animated: true)
    }

    // V219 (#5): „Sidebar weiter nicht schließbar … hässliche Einblendung" — die
    // Seitenleiste fährt jetzt WEICH von links ein/aus (Slide + Fade) und hat VIER
    // Close-Wege: ✕ in der Sidebar, Dim-Tap rechts, Zurück-Knopf, Hamburger-Toggle.
    func closeChatSidebar(animated: Bool) {
        guard chatSidebarVisible else { return }
        chatSidebarVisible = false
        applyChatSidebarState(animated: animated)
    }

    private func applyChatSidebarState(animated: Bool) {
        let visible = chatSidebarVisible
        // V223 (#8): „der Menüknopf ist auch weg und auszublenden … einfach komplett
        // verschwindet" — bei offener Sidebar ist der Hamburger weg.
        chatMenuButton.isHidden = visible
        let apply = {
            self.chatSidebarView.alpha = visible ? 1 : 0
            self.chatSidebarView.transform = visible
                ? .identity : CGAffineTransform(translationX: -28, y: 0)
            self.chatSidebarDim.alpha = visible ? 1 : 0
        }
        let finish = {
            self.chatSidebarView.isUserInteractionEnabled = visible
            self.chatSidebarDim.isUserInteractionEnabled = visible
        }
        if animated {
            chatSidebarView.isHidden = false
            chatSidebarDim.isHidden = false
            UIView.animate(withDuration: 0.28, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                apply()
            } completion: { _ in
                if !self.chatSidebarVisible {
                    self.chatSidebarView.isHidden = true
                    self.chatSidebarDim.isHidden = true
                }
                finish()
            }
        } else {
            apply()
            chatSidebarView.isHidden = !visible
            chatSidebarDim.isHidden = !visible
            finish()
        }
    }

    private func showDetail(title: String) {
        installKeyboardObserversIfNeeded()
        guard !detailVisible else { return }
        // V235 (#1): Kachel-Tap mit Auswahl-Haptik (wie die übrigen Seiten).
        globeSelectionHaptic()
        exitChatSelectionMode()
        detailVisible = true
        detailView.isHidden = false
        detailView.accessibilityLabel = title
        // V213 (#4): nur die YouTube-Detail-Seite zeigt Link + Abspielen + Player.
        let isVideo = (title == "YouTube")
        videoPromptLabel.isHidden = !isVideo
        videoLinkField.isHidden = !isVideo
        playButton.isHidden = !isVideo
        // V217 (Web): eigener Mini-Browser mit Adressleiste.
        let isWeb = (title == "Web")
        browserBackButton.isHidden = !isWeb
        browserForwardButton.isHidden = !isWeb
        browserAddressField.isHidden = !isWeb
        browserGoButton.isHidden = true // V218 (#9): Go-Button WEG.
        browserHideBarButton.isHidden = !isWeb || browserBarHidden
        browserReloadButton.isHidden = !isWeb
        browserWebView.isHidden = !isWeb
        browserProgress.isHidden = true
        if isWeb, browserWebView.url == nil {
            // V218 (#9): „zuletzt gesuchte Seite öffnen" — kein Startscreen mehr.
            if let last = UserDefaults.standard.string(forKey: Self.browserLastURLKey),
               let url = URL(string: last) {
                browserAddressField.text = last
                browserWebView.load(URLRequest(url: url))
            } else {
                browserWebView.loadHTMLString(browserStartHTML, baseURL: nil)
            }
        }
        // V215 (#3): „KI-Assistent" bekommt unten die Chat-TextBox wie bei YouTube.
        let isChat = (title == "KI-Assistent")
        // V227 (#8): Chat-Chrome folgt NUR diesem Modus (kein Leck nach Web/YouTube).
        isChatDetailActive = isChat
        // V218 (#9): „Wie kann ich dir helfen?" NUR beim KI-Assistenten — sonst nie.
        chatHelpLabel.isHidden = !isChat || !chatAttachments.isEmpty || !chatMessageViews.isEmpty
        chatMenuButton.isHidden = !isChat
        chatPlusButton.isHidden = !isChat
        chatInputTextView.isHidden = !isChat
        chatSendButton.isHidden = !isChat
        chatAttachmentsBar.isHidden = !isChat || chatAttachments.isEmpty
        // V224 (#7): Sync-Status, Verlauf und Limits nur beim KI-Assistenten.
        chatSyncLabel.isHidden = !isChat
        chatHistoryScroll.isHidden = !isChat
        chatDailyLabel.isHidden = !isChat
        chatDailyBarBack.isHidden = !isChat
        if !isChat {
            chatRateLabel.isHidden = true
        }
        // V234 (#3b): KEIN Auto-Laden beim Öffnen mehr (V229 war zu aufdringlich:
        // der alte Verlauf füllte die leere Chat-Ansicht ungefragt). Die
        // gespeicherten Verläufe bleiben jederzeit in Menu → „Ältere Chats“
        // erreichbar; hier startet der Chat immer leer (frischer Zustand).
        if isChat {
            chatHelpLabel.isHidden = !chatAttachments.isEmpty || !chatMessageViews.isEmpty
        }
        refreshChatChrome()
        if !isVideo {
            playerView.isHidden = true
            playerView.loadHTMLString("", baseURL: nil)
        }
        setNeedsLayout()
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.gridScroll.alpha = 0
            self.detailView.alpha = 1
        } completion: { _ in
            self.gridScroll.isHidden = true
        }
    }

    @objc private func backTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeSelectionHaptic()
        guard detailVisible else { return }
        // V216 (G3): „mit dem Zurück Button oben links macht man die Seitenleiste wieder
        // weg" — solange die „Chats:"-Seite offen ist, schließt NUR sie.
        if chatSidebarVisible {
            // V219 (#5): Zurück = Close-Weg 3.
            closeChatSidebar(animated: true)
            return
        }
        // V215 (#3): KI-Chat beim Verlassen zurücksetzen.
        chatInputTextView.text = ""
        chatInputH = 30
        chatSidebarVisible = false
        applyChatSidebarState(animated: false)
        chatAttachments.removeAll()
        refreshChatAttachments()
        chatInputTextView.resignFirstResponder()
        // V214 (#3): „beim Abspielen … zurück Knopf oben links führt einen zurück zu
        // der link Eingabe" — im Play-Modus zurück zur Eingabe, nicht raus.
        if !playerView.isHidden {
            playerView.stopLoading()
            playerView.loadHTMLString("", baseURL: nil)
            playerView.isHidden = true
            videoPromptLabel.isHidden = false
            videoLinkField.isHidden = false
            playButton.isHidden = false
            // V221 (#6): Einklapp-Zustand beim Verlassen sauber zurücksetzen.
            if videoCollapsed {
                videoCollapsed = false
            }
            setNeedsLayout()
            return
        }
        // V213 (#4): Wiedergabe beim Verlassen stoppen.
        playerView.loadHTMLString("", baseURL: nil)
        playerView.isHidden = true
        isChatDetailActive = false
        detailVisible = false
        gridScroll.isHidden = false
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.gridScroll.alpha = 1
            self.detailView.alpha = 0
        } completion: { _ in
            self.detailView.isHidden = true
        }
    }

    // MARK: - Close

    @objc private func closeTapped() {
        // V236 (#1): Haptik an jedem Element des Fensters.
        globeImpactHaptic()
        // V223 (#8): „Tastatur bleibt auch nach Schließen des Globe-Fensters offen"
        // — beim Schließen wird IMMER die Texteingabe beendet.
        endEditing(true)
        onClose?()
    }

    // MARK: - Drag (überall neben dem Kreuz — darf über die Ränder)

    @objc private func handleDragPan(_ g: UIPanGestureRecognizer) {
        guard let superview else { return }
        // „Ziehen geht überall" — aber NICHT auf ✕ oder Greifer.
        if g.state == .began {
            let locNow = g.location(in: self)
            let trNow = g.translation(in: self)
            let local = CGPoint(x: locNow.x - trNow.x, y: locNow.y - trNow.y)
            if closeButton.frame.contains(local) || resizeGrabber.frame.contains(local) {
                g.state = .cancelled
                return
            }
            panStartFrame = frame
        }
        guard g.state == .changed else { return }
        let t = g.translation(in: superview)
        var f = panStartFrame.offsetBy(dx: t.x, dy: t.y)
        // Darf über die Ränder hinaus — aber der Ziehbereich (Kopfzeile mit ✕,
        // mindestens 120×44) bleibt sichtbar.
        let visibleW: CGFloat = 120
        let visibleH: CGFloat = 44
        f.origin.x = max(min(f.origin.x, superview.bounds.width - visibleW),
                         visibleW - f.width)
        f.origin.y = max(min(f.origin.y, superview.bounds.height - visibleH),
                         visibleH - f.height)
        frame = f
    }

    // MARK: - Resize (oben bleibt fix — der Greifer behält den Abstand nach oben)

    /// V234 (#3a): Schaltet zwischen Live-Resize (nur billiges Frame-Layout,
    /// Chat-Inhalt bleibt unvermessen stehen) und dem finalen Inhalts-Layout
    /// am Gestenende um. Das finale Layout läuft genau einmal pro Geste.
    private func setLiveResizeActive(_ active: Bool) {
        guard isResizing != active else { return }
        isResizing = active
        for entry in chatMessageViews {
            entry.markdown?.defersContentLayout = active
        }
        if !active {
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    @objc private func handleResizePan(_ g: UIPanGestureRecognizer) {
        guard let superview else { return }
        switch g.state {
        case .began:
            resizeStartFrame = frame
            setLiveResizeActive(true)
        case .changed:
            let t = g.translation(in: superview)
            var size = CGSize(width: resizeStartFrame.width + t.x,
                              height: resizeStartFrame.height + t.y)
            size.width = max(Self.minSize.width, size.width)
            size.height = max(Self.minSize.height, size.height)
            // Nicht über den Bildschirmrand hinauswachsen.
            size.width = min(size.width, superview.bounds.width - resizeStartFrame.origin.x)
            size.height = min(size.height, superview.bounds.height - resizeStartFrame.origin.y)
            // V231 (#5c): Ganze Punkte — verhindert Layout-Thrash durch
            // fraktionale Breiten beim Ziehen (s. layoutChatMessages-Cache).
            size.width = max(Self.minSize.width, size.width.rounded())
            size.height = max(Self.minSize.height, size.height.rounded())
            size.width = min(size.width, superview.bounds.width - resizeStartFrame.origin.x)
            size.height = min(size.height, superview.bounds.height - resizeStartFrame.origin.y)
            // Oberer Rand bleibt fix (Greifer behält den Abstand nach oben).
            frame = CGRect(x: resizeStartFrame.origin.x, y: resizeStartFrame.origin.y,
                           width: size.width, height: size.height)
            setNeedsLayout()
        case .ended, .cancelled, .failed:
            // V234 (#3a): Einmaliges finales Relayout des Chat-Inhalts.
            setLiveResizeActive(false)
        default:
            break
        }
    }

    // MARK: - Rotation/Resize: nie hinterm Bildschirm

    @objc private func clampOnScreen() {
        clampFullyOnScreen()
    }

    func clampFullyOnScreen() {
        guard let superview else { return }
        var f = frame
        f.size.width = min(f.size.width, superview.bounds.width)
        f.size.height = min(f.size.height, superview.bounds.height)
        f.origin.x = max(0, min(f.origin.x, superview.bounds.width - f.size.width))
        // V228 (#5f): Bei aktiver Tastatur (eigenes Textfeld) darf das Fenster
        // über die Oberkante hinausragen, damit die Textbox über der Tastatur
        // sichtbar bleibt — mindestens ein Streifen der Titelleiste bleibt
        // erreichbar. Vorher klemmte `origin.y >= 0` das Fenster an die
        // Oberkante (und der Host rief dies bei jedem Layout erneut), sodass
        // die Textbox hinter der Tastatur verschwand.
        let minY: CGFloat = keyboardShiftY > 0 ? min(0, 72 - f.size.height) : 0
        f.origin.y = max(minY, min(f.origin.y, superview.bounds.height - f.size.height))
        // V221 (#6): „Fenster darf bei Start/Multitasking-Größenänderung nie hinter den
        // Rand geraten" — NUR bei tatsächlicher Änderung setzen (sonst Endlos-Layout).
        if frame != f {
            frame = f
            setNeedsLayout()
        }
    }
}


// MARK: - V210 (#5): Raster-Button (quadratisch, Titel UNTEN, kein Icon)

final class GlobeGridButton: UIControl {
    /// V237 (#1): Haptik an JEDEM Element — auch an den Raster-Kacheln selbst.
    private let box = UIView()
    /// V238 (#1): Farbiges Blattwerk-Icon oben mittig (Titel darunter).
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var isHovering = false
    /// V211 (#5): Titel des Felds (für die Detail-Seite).
    let titleText: String
    var onTap: (() -> Void)?

    init(title: String, iconName: String? = nil) {
        titleText = title
        super.init(frame: .zero)
        box.backgroundColor = UIColor(white: 0.30, alpha: 1)
        box.layer.cornerRadius = 0
        box.isUserInteractionEnabled = false
        addSubview(box)
        // V238 (#1): Farbiges Blattwerk-Icon oben mittig, Titel darunter.
        // V240 (#3): Icon wird NACH der Box eingehängt — vorher lag die opake
        // Box (frame = bounds) ÜBER dem Icon und deckte es komplett zu
        // („Icons im Raster nicht sichtbar“, seit V238; Assets + .module
        // waren die ganze Zeit korrekt).
        if let iconName, let icon = UIImage(named: iconName, in: .module, compatibleWith: nil) {
            iconView.image = icon
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            addSubview(iconView)
        }
        // V211 (#5): „der Text soll im Feld sein und der Titel auch passend skaliert"
        // — Label mittig INNEN, skaliert auf die Feldbreite.
        titleLabel.text = title
        titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = UIColor.white.withAlphaComponent(0.90)
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.55
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { return nil }

    @objc private func tapped() {
        // V239 (#1): Haptik kommt zentral vom Touch-Down (Pencil-Routing).
        onTap?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        box.frame = bounds
        // V238 (#1): Icon oben mittig, Titel darunter — beide skalieren mit
        // der Kachelgröße; ohne Icon bleibt der Titel mittig wie bisher.
        if iconView.image != nil {
            let iconSide = max(18, min(bounds.width, bounds.height) * 0.44)
            let iconY = max(6, bounds.height * 0.10)
            iconView.frame = CGRect(x: round((bounds.width - iconSide) * 0.5), y: iconY,
                                    width: iconSide, height: iconSide)
            let titleY = iconY + iconSide + 4
            titleLabel.frame = CGRect(x: 8, y: titleY, width: max(0, bounds.width - 16),
                                      height: max(14, bounds.height - titleY - 4))
        } else {
            titleLabel.frame = bounds.insetBy(dx: 8, dy: 8)
        }
    }

    override var isHighlighted: Bool {
        didSet { refreshShade() }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        switch g.state {
        case .began, .changed: isHovering = true
        default: isHovering = false
        }
        refreshShade()
    }

    private func refreshShade() {
        // grau → heller beim Hovern → noch heller beim Klick.
        let white: CGFloat = isHighlighted ? 0.48 : (isHovering ? 0.40 : 0.30)
        // V234 (#3c): Klickfeedback sofort, Hover nur kurz weich.
        if isHighlighted {
            UIView.performWithoutAnimation {
                self.box.backgroundColor = UIColor(white: white, alpha: 1)
            }
        } else {
            UIView.animate(withDuration: 0.08) {
                self.box.backgroundColor = UIColor(white: white, alpha: 1)
            }
        }
    }
}

/// V240 (#1): PASSIVER Pencil-Beobachter (ersetzt das V238-Press-Feedback).
/// Erkennt NIE — bleibt dauerhaft in `.possible` und verändert nichts an
/// den Controls (kein Skalieren, kein Schlucken; die echten Aktionen
/// laufen unverändert). Meldet nur Pencil-Down und Pencil-Tap
/// (Down + Up auf derselben UIControl) für die Canvas-Haptik.
final class GlobePressFeedbackGestureRecognizer: UIGestureRecognizer {
    var onPencilDown: ((CGPoint) -> Void)?
    var onPencilTap: ((CGPoint) -> Void)?

    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var startControl: UIControl?

    private func control(at point: CGPoint) -> UIControl? {
        guard let v = view, let hit = v.hitTest(point, with: nil) else { return nil }
        var cur: UIView? = hit
        while let c = cur {
            if let ctrl = c as? UIControl, !ctrl.isHidden, ctrl.alpha > 0.01,
               ctrl.isUserInteractionEnabled {
                return ctrl
            }
            cur = c.superview
        }
        return nil
    }

    private func clearTracking() {
        trackedTouch = nil
        startControl = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first, touch.type == .pencil, let view else { return }
        trackedTouch = touch
        startPoint = touch.location(in: view)
        startControl = control(at: startPoint)
        onPencilDown?(startPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch), let view else { return }
        let p = touch.location(in: view)
        if hypot(p.x - startPoint.x, p.y - startPoint.y) > 12 {
            startControl = nil // Ziehen statt Tippen — kein Tap-Feedback.
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch), let view,
              let beginControl = startControl else {
            clearTracking()
            return
        }
        let end = touch.location(in: view)
        if control(at: end) === beginControl {
            onPencilTap?(end)
        }
        clearTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        clearTracking()
    }

    override func reset() {
        super.reset()
        clearTracking()
    }
}
