import SwiftUI
import UIKit

extension Notification.Name {
    static let goodNotesIncomingShareURL = Notification.Name("de.mertastudios.goodnotes.incomingShareURL")
    /// V203 (#5d): a fresh iPadOS window opened via "In neuem Fenster öffnen" and reports
    /// the document/page it should display.
    static let goodNotesOpenInNewWindow = Notification.Name("de.mertastudios.goodnotes.openInNewWindow")
}

@main
struct GoodNotesBetaV242App: App {
    init() {
        // V190 (#13) / V191 (#13): Warm only the lightweight metadata index & tab list on startup
        // (NEVER preloads all documents/pages so 1,000+ docs × 1,000+ pages start instantaneously).
        _ = DocumentLibraryStore.shared
    }

    var body: some Scene {
        WindowGroup {
            NotebookSurface()
                .ignoresSafeArea()
                .onOpenURL { url in
                    // V186 (#13): Entering via iOS Share Sheet / "In App öffnen" opens the empty
                    // "Importieren" modal and closes any other open windows/modals.
                    NotificationCenter.default.post(name: .goodNotesIncomingShareURL, object: url)
                }
                .onContinueUserActivity(OpenInNewWindow.activityType) { activity in
                    // V203 (#5d): THIS window was just opened by "In neuem Fenster öffnen".
                    NotificationCenter.default.post(
                        name: .goodNotesOpenInNewWindow, object: nil, userInfo: activity.userInfo)
                }
        }
    }
}

/// Hosts `HomeScreenView` and `NotebookView` inside a single UIViewController.
/// App starts on the Home Screen ("GoodNotes Advanced"); the live `NotebookView`
/// stays resident in memory when navigating back Home so all open tabs remain untouched.
/// Defers horizontal screen-edge gestures so iPadOS delivers Apple Pencil contact immediately (V88 #9).
private final class NotebookHostViewController: UIViewController, UIGestureRecognizerDelegate {
    private let rootView = UIView(frame: .zero)
    private let homeScreenView = HomeScreenView(frame: .zero)
    private let editorClipContainer = UIView(frame: .zero)
    private let notebookView = NotebookView(frame: .zero)
    /// V236 (#4): Bleistift-Schatten auf dem Home-Bildschirm — im Editor malt
    /// `NotebookView` seinen eigenen; hier dieselbe Overlay-Klasse mit denselben
    /// Pose-Quellen (Kontakt: PencilPoseRecognizer, Schwebe: Hover-Recognizer).
    private let pencilShadowOverlay = PencilHoverOverlay(frame: .zero)
    private let pencilPoseObserver = PencilPoseRecognizer()
    private weak var homeSettingsOverlay: SettingsModalOverlayView?
    private weak var homeMoreTemplatesOverlay: MoreTemplatesOverlayView?
    private weak var homeCoverTemplatesOverlay: CoverTemplatesOverlayView?
    private weak var importModalOverlay: ImportModalOverlayView?
    private var shareURLObserver: NSObjectProtocol?
    private var isShowingEditor = false
    private var isTransitioning = false
    private var hasPlayedInitialHomeAnimation = false

    deinit {
        if let shareURLObserver {
            NotificationCenter.default.removeObserver(shareURLObserver)
        }
    }

    /// V236 (#4): Pencil-Schwebepose für den Home-Schatten (nur wenn der
    /// Editor nicht sichtbar ist — dort malt NotebookView seinen eigenen).
    @objc private func handlePencilHover(_ gesture: UIHoverGestureRecognizer) {
        guard !isShowingEditor else {
            pencilShadowOverlay.showShadow = false
            return
        }
        switch gesture.state {
        case .began, .changed:
            pencilShadowOverlay.location = gesture.location(in: rootView)
            pencilShadowOverlay.azimuth = gesture.azimuthAngle(in: rootView)
            pencilShadowOverlay.altitude = gesture.altitudeAngle
            pencilShadowOverlay.showShadow = true
            pencilShadowOverlay.setNeedsDisplay()
        default:
            pencilShadowOverlay.showShadow = false
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    override func loadView() {
        rootView.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .black : .white
        }
        view = rootView

        // Keep Home Screen visible at launch.
        homeScreenView.hostViewController = self
        rootView.addSubview(homeScreenView)

        // Editor lives inside a dedicated clip container for the button-emerge zoom transition.
        editorClipContainer.backgroundColor = .clear
        editorClipContainer.clipsToBounds = false
        editorClipContainer.isHidden = true
        rootView.addSubview(editorClipContainer)

        // V236 (#4): Schattenlage zwischen Home und Editor — auf dem Home
        // frei sichtbar, im Editor unter dem Clip-Container verdeckt (der
        // Editor malt seinen eigenen). Darunterliegend auch unter dem
        // Weltkugel-Fenster, das `detachGlobeForHome` später darüber hängt.
        pencilShadowOverlay.frame = rootView.bounds
        pencilShadowOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pencilShadowOverlay.isUserInteractionEnabled = false
        pencilShadowOverlay.showShadow = false
        // V242 (#2): Adaptive Schattenfarbe auch auf dem Home-Bildschirm
        // (dunkle Cover/Kacheln ⇒ weißer Schatten) — gleiche Probe wie im Editor.
        pencilShadowOverlay.backgroundLuminanceProvider = { [weak self] rect in
            self?.homeShadowBackgroundLuminance(in: rect) ?? 1
        }
        rootView.insertSubview(pencilShadowOverlay, belowSubview: editorClipContainer)
        pencilPoseObserver.cancelsTouchesInView = false
        pencilPoseObserver.delaysTouchesBegan = false
        pencilPoseObserver.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pencilPoseObserver.onPose = { [weak self] touch, contacting in
            guard let self, !self.isShowingEditor else { return }
            self.pencilShadowOverlay.location = touch.location(in: self.rootView)
            self.pencilShadowOverlay.azimuth = touch.azimuthAngle(in: self.rootView)
            self.pencilShadowOverlay.altitude = touch.altitudeAngle
            self.pencilShadowOverlay.showShadow = true
            self.pencilShadowOverlay.setNeedsDisplay()
            _ = contacting
        }
        rootView.addGestureRecognizer(pencilPoseObserver)
        let pencilHover = UIHoverGestureRecognizer(target: self, action: #selector(handlePencilHover(_:)))
        pencilHover.delegate = self
        pencilHover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        rootView.addGestureRecognizer(pencilHover)

        notebookView.hostViewController = self
        // V224 (#7): Senden ohne Anbieter/Key im KI-Chat → KI-Anbieter-Einstellungen.
        notebookView.onOpenAISettings = { [weak self] in
            self?.presentHomeSettingsOverlay(openAIProvider: true)
        }
        notebookView.onTapHome = { [weak self] in
            self?.notebookView.prepareForReturningHome()
            self?.transitionEditorToHome()
        }
        // V190 (#13): Closing the last open tab in Bar 1 is allowed and returns straight to Home.
        notebookView.onAllTabsClosed = { [weak self] in
            self?.transitionEditorToHome()
        }
        editorClipContainer.addSubview(notebookView)

        homeScreenView.onOpenDocument = { [weak self] docID, sourceView in
            self?.openDocumentFromHome(id: docID, sourceView: sourceView)
        }
        homeScreenView.onExportDocument = { [weak self] doc in
            guard let self else { return }
            self.notebookView.presentExportForHomeDocument(doc, in: self.rootView)
        }
        homeScreenView.onTapSettings = { [weak self] in
            self?.presentHomeSettingsOverlay()
        }

        shareURLObserver = NotificationCenter.default.addObserver(
            forName: .goodNotesIncomingShareURL,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            // V204 (#8c): die geteilte URL mitgeben — das Fenster analysiert den Inhalt.
            let sharedURL = note.object as? URL
            let myScene = self.view.window?.windowScene
            // V207 (#8b): Gezielte Weiterleitung — NUR das Zielfenster reagiert. Andere
            // Fenster bleiben unangetastet („jedes Fenster soll für sich selber arbeiten").
            if let target = note.userInfo?["targetScene"] as? UIWindowScene {
                guard target === myScene else { return }
                Task { @MainActor [weak self] in
                    self?.presentShareImportModal(shareURL: sharedURL)
                }
                return
            }
            // V207 (#8a): „Importieren öffnet immer ein neues App-Fenster" — das per URL
            // frisch erzeugte Fenster leitet den Import in ein BEREITS offenes Fenster weiter
            // und schließt sich selbst. Kein neues App-Fenster pro Import mehr.
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let myScene, scenes.count > 1, let other = scenes.first(where: { $0 !== myScene }) {
                NotificationCenter.default.post(
                    name: .goodNotesIncomingShareURL,
                    object: sharedURL,
                    userInfo: ["targetScene": other])
                UIApplication.shared.requestSceneSessionActivation(
                    other.session, userActivity: nil, options: nil, errorHandler: nil)
                UIApplication.shared.requestSceneSessionDestruction(
                    myScene.session, options: nil, errorHandler: nil)
                return
            }
            Task { @MainActor [weak self] in
                self?.presentShareImportModal(shareURL: sharedURL)
            }
        }

        // V203 (#5d): open the requested document in THIS (freshly opened) window.
        NotificationCenter.default.addObserver(
            forName: .goodNotesOpenInNewWindow,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, self.view.window?.isKeyWindow == true else { return }
            let docID = (note.userInfo?[OpenInNewWindow.documentIDKey] as? String)
                .flatMap(UUID.init(uuidString:))
            guard let docID else { return }
            self.openDocumentFromHome(id: docID, sourceView: nil)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds
        guard b.width > 1, b.height > 1 else { return }

        if !isTransitioning {
            homeScreenView.frame = b
            editorClipContainer.transform = .identity
            editorClipContainer.frame = b
            notebookView.transform = .identity
            notebookView.frame = b
        }
        homeSettingsOverlay?.frame = b
        homeMoreTemplatesOverlay?.frame = b
        homeCoverTemplatesOverlay?.frame = b
        importModalOverlay?.frame = b

        if !hasPlayedInitialHomeAnimation && !isShowingEditor {
            hasPlayedInitialHomeAnimation = true
            homeScreenView.replayTitleWriteAnimation()
        }
    }

    // MARK: - V190 (#12/#13): Opening a Document from Home with Dimmed Apple Spinner & Zoom

    private var homeOpenLoadingOverlay: UIView?

    private func showHomeLoadingSpinner() {
        guard homeOpenLoadingOverlay == nil else { return }
        let dim = UIView(frame: rootView.bounds)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        dim.isUserInteractionEnabled = true
        dim.alpha = 0
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        dim.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: dim.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: dim.centerYAnchor)
        ])
        rootView.addSubview(dim)
        rootView.bringSubviewToFront(dim)
        homeOpenLoadingOverlay = dim
        UIView.animate(withDuration: 0.14) { dim.alpha = 1 }
    }

    private func hideHomeLoadingSpinner() {
        guard let dim = homeOpenLoadingOverlay else { return }
        homeOpenLoadingOverlay = nil
        UIView.animate(withDuration: 0.14, animations: { dim.alpha = 0 }) { _ in
            dim.removeFromSuperview()
        }
    }

    /// Loads `id` asynchronously via `NotebookView.openDocument` (showing the dimmed centered
    /// Apple spinner when loading from disk) and then zooms the Editor open out of `sourceView`.
    private func openDocumentFromHome(id: UUID, sourceView: UIView?) {
        guard !isTransitioning, !isShowingEditor else { return }
        homeScreenView.dismissPopovers(animated: false)
        // Delay spinner slightly (70 ms) so already-resident tab switches feel instantaneous while
        // disk reads show a crisp dimmed centered Apple activity indicator.
        var finished = false
        let spinnerWork = DispatchWorkItem { [weak self] in
            guard let self, !finished else { return }
            self.showHomeLoadingSpinner()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07, execute: spinnerWork)
        rootView.isUserInteractionEnabled = false
        // V219 (#6/#8): „gar nichts geht mehr … App neu starten" — die Freigabe hing
        // an EINEM Callback. Jetzt: finishOnce + Timeout-Failsafe, damit die
        // Oberfläche GARANTIERT wieder bedienbar wird („1000x zuverlässiger").
        var unlockOnce: (() -> Void)!
        unlockOnce = { [weak self] in
            guard let self, !finished else { return }
            finished = true
            spinnerWork.cancel()
            self.hideHomeLoadingSpinner()
            self.rootView.isUserInteractionEnabled = true
        }
        // Failsafe: nach 8 s wird die Oberfläche FREIGEGEBEN (falls der Lade-Callback
        // hängen bleibt) — das echte Öffnen passiert zusätzlich IMMER, wenn er kommt.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { unlockOnce() }

        notebookView.openDocument(id: id, preloadedPages: nil) { [weak self] in
            self?.rootView.isUserInteractionEnabled = true
            unlockOnce()
            self?.transitionHomeToEditor(from: sourceView)
        }
    }

    /// V235 (#3a/e): Erzeugt aus dem Home heraus ein echtes Handschrift-Übungsdokument
    /// im Editor. Ist der Editor schon sichtbar, wird der Tab direkt erzeugt; sonst
    /// läuft über der Home→Editor-Transition ein Blocker mit Spinner (statt einer
    /// festen Wartezeit) und der Tab entsteht exakt beim Animationsende.
    private func createHandwritingFromHome(named name: String) {
        if isShowingEditor {
            notebookView.createHandwritingTemplateTab(named: name)
            return
        }
        showHomeLoadingSpinner()
        transitionHomeToEditor(from: nil) { [weak self] in
            self?.hideHomeLoadingSpinner()
            self?.notebookView.createHandwritingTemplateTab(named: name)
        }
    }

    // MARK: - V185 / V186 / V190: Home <-> Editor Zoom Transitions

    /// Opens the Editor by zooming out of the tapped notebook preview card (or screen center if nil).
    private func transitionHomeToEditor(from sourceView: UIView?, completion: (() -> Void)? = nil) {
        guard !isTransitioning, !isShowingEditor else { return }
        let full = view.bounds
        guard full.width > 1, full.height > 1 else { return }
        isTransitioning = true
        isShowingEditor = true
        pencilShadowOverlay.isHidden = true

        homeScreenView.dismissPopovers(animated: false)
        homeSettingsOverlay?.removeFromSuperview()
        homeSettingsOverlay = nil
        homeMoreTemplatesOverlay?.removeFromSuperview()
        homeMoreTemplatesOverlay = nil

        let btnRect: CGRect
        if let sourceView, sourceView.window != nil {
            let converted = sourceView.convert(sourceView.bounds, to: view)
            btnRect = (converted.width >= 20 && converted.height >= 20)
                ? converted
                : CGRect(x: full.midX - 58, y: full.midY - 76, width: 116, height: 152)
        } else {
            btnRect = CGRect(x: full.midX - 58, y: full.midY - 76, width: 116, height: 152)
        }
        let btnCorner: CGFloat = 14

        // Ensure the Editor lays out at full screen resolution before scaling down into the button.
        editorClipContainer.layer.removeAllAnimations()
        notebookView.layer.removeAllAnimations()
        homeScreenView.layer.removeAllAnimations()

        editorClipContainer.isHidden = false
        editorClipContainer.alpha = 1
        editorClipContainer.clipsToBounds = true
        editorClipContainer.layer.cornerCurve = .continuous
        editorClipContainer.layer.cornerRadius = btnCorner
        editorClipContainer.transform = .identity
        editorClipContainer.frame = full

        notebookView.transform = .identity
        notebookView.bounds = CGRect(origin: .zero, size: full.size)
        notebookView.center = CGPoint(x: full.midX, y: full.midY)
        notebookView.setNeedsLayout()
        notebookView.layoutIfNeeded()

        // Scale the entire live Editor right inside the `Öffnen` button bounds.
        let scaleX = max(0.05, btnRect.width / full.width)
        let scaleY = max(0.05, btnRect.height / full.height)
        let startScale = max(scaleX, scaleY)

        editorClipContainer.frame = btnRect
        notebookView.center = CGPoint(x: btnRect.width * 0.5, y: btnRect.height * 0.5)
        notebookView.transform = CGAffineTransform(scaleX: startScale, y: startScale)

        rootView.isUserInteractionEnabled = false

        // V186 (#11): Deliberately slower, more graceful opening transition.
        UIView.animate(withDuration: 0.78, delay: 0,
                       usingSpringWithDamping: 0.91, initialSpringVelocity: 0.08,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.editorClipContainer.frame = full
            self.editorClipContainer.layer.cornerRadius = 0
            self.notebookView.center = CGPoint(x: full.midX, y: full.midY)
            self.notebookView.transform = .identity
            self.homeScreenView.alpha = 0
            self.homeScreenView.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
        } completion: { _ in
            self.editorClipContainer.clipsToBounds = false
            self.editorClipContainer.layer.cornerRadius = 0
            self.homeScreenView.isHidden = true
            self.homeScreenView.transform = .identity
            self.homeScreenView.alpha = 1
            self.isTransitioning = false
            self.rootView.isUserInteractionEnabled = true
            self.view.setNeedsLayout()
            // V210 (#5): Weltkugel-Fenster zurück unter die Bars.
            self.notebookView.reattachGlobeFromHome()
            completion?()
        }
    }

    /// Returns to the Home Screen by shrinking the entire Editor smoothly down toward screen center
    /// while revealing the Home Screen and replaying the cursive "GoodNotes Advanced" write animation.
    /// All open tabs remain completely untouched in memory inside `notebookView`.
    private func transitionEditorToHome() {
        guard !isTransitioning, isShowingEditor else { return }
        let full = view.bounds
        guard full.width > 1, full.height > 1 else { return }
        isTransitioning = true
        isShowingEditor = false
        pencilShadowOverlay.isHidden = false
        // V210 (#5): „das Fenster verschwindet wenn man zum Home Bildschirm geht fixe
        // das" — das Weltkugel-Fenster bleibt über dem Home sichtbar.
        notebookView.detachGlobeForHome(into: view)

        homeScreenView.layer.removeAllAnimations()
        editorClipContainer.layer.removeAllAnimations()
        notebookView.layer.removeAllAnimations()

        homeScreenView.frame = full
        homeScreenView.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        homeScreenView.alpha = 0
        homeScreenView.isHidden = false
        // V207 (#8c): Filter-Reset + Relayout OHNE Animation — sonst wackeln beim
        // Zurückkehren kurz alle Dokument-Kacheln („wackeln immer noch alle kurz komisch").
        UIView.performWithoutAnimation {
            self.homeScreenView.resetFilterToDefault()
            self.homeScreenView.layoutIfNeeded()
        }
        homeScreenView.prepareForTitleWriteAnimation()

        editorClipContainer.frame = full
        editorClipContainer.transform = .identity
        editorClipContainer.alpha = 1
        editorClipContainer.clipsToBounds = true
        editorClipContainer.layer.cornerCurve = .continuous
        editorClipContainer.layer.cornerRadius = 0

        notebookView.transform = .identity
        notebookView.bounds = CGRect(origin: .zero, size: full.size)
        notebookView.center = CGPoint(x: full.midX, y: full.midY)

        rootView.isUserInteractionEnabled = false

        // V186 (#11): Deliberately slower, unhurried closing transition back to Home.
        UIView.animate(withDuration: 0.68, delay: 0,
                       usingSpringWithDamping: 0.93, initialSpringVelocity: 0.06,
                       options: [.beginFromCurrentState, .curveEaseOut]) {
            self.editorClipContainer.transform = CGAffineTransform(scaleX: 0.14, y: 0.14)
            self.editorClipContainer.layer.cornerRadius = 42
            self.editorClipContainer.alpha = 0
            self.homeScreenView.alpha = 1
            self.homeScreenView.transform = .identity
        } completion: { _ in
            self.editorClipContainer.isHidden = true
            self.editorClipContainer.clipsToBounds = false
            self.editorClipContainer.layer.cornerRadius = 0
            self.editorClipContainer.transform = .identity
            self.editorClipContainer.alpha = 1
            self.isTransitioning = false
            self.rootView.isUserInteractionEnabled = true
            self.homeScreenView.replayTitleWriteAnimation()
        }
    }

    // MARK: - Home Screen & Share Sheet Modals

    /// V224 (#7): `openAIProvider: true` öffnet direkt „KI-Anbieter" (KI-Chat
    /// ohne Anbieter/Key gesendet).
    /// V242 (#2): Mittlere Helligkeit (0...1) des Home-Hintergrunds in einem
    /// Rechteck (rootView-Koordinaten) für die adaptive Schattenfarbe.
    private func homeShadowBackgroundLuminance(in rect: CGRect) -> CGFloat {
        let sampleRect = rect.intersection(rootView.bounds)
        guard sampleRect.width > 8, sampleRect.height > 8 else { return 1 }
        let wasHidden = pencilShadowOverlay.isHidden
        let wasAlpha = pencilShadowOverlay.alpha
        pencilShadowOverlay.isHidden = true
        // Die schwebende Live-Vorschau (45 %) nicht mitproben — sie würde helle
        // Flächen dunkler (Strich) oder umgekehrt verfälschen.
        let previewWasHidden = livePreviewViews.map { $0.isHidden }
        livePreviewViews.forEach { $0.isHidden = true }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 0.25
        format.opaque = true
        let size = CGSize(width: max(8, sampleRect.width * 0.25),
                          height: max(8, sampleRect.height * 0.25))
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { _ in
            if let ctx = UIGraphicsGetCurrentContext() {
                ctx.translateBy(x: -sampleRect.minX, y: -sampleRect.minY)
            }
            rootView.drawHierarchy(in: rootView.bounds, afterScreenUpdates: false)
        }
        pencilShadowOverlay.isHidden = wasHidden
        pencilShadowOverlay.alpha = wasAlpha
        for (view, hidden) in zip(livePreviewViews, previewWasHidden) { view.isHidden = hidden }
        guard let cgImage = image.cgImage, let dataProvider = cgImage.dataProvider,
              let cfData = dataProvider.data else { return 1 }
        let length = CFDataGetLength(cfData)
        guard length > 0, cgImage.bitsPerPixel == 32 else { return 1 }
        var bytes = [UInt8](repeating: 0, count: length)
        CFDataGetBytes(cfData, CFRange(location: 0, length: length), &bytes)
        let width = cgImage.width, height = cgImage.height
        let stride = cgImage.bytesPerRow
        var total: CGFloat = 0
        var count = 0
        var y = 0
        while y < height {
            let rowStart = y * stride
            var x = 0
            while x < width {
                let i = rowStart + x * 4
                if i + 2 < length {
                    let r = CGFloat(bytes[i]) / 255
                    let g = CGFloat(bytes[i + 1]) / 255
                    let b = CGFloat(bytes[i + 2]) / 255
                    total += 0.2126 * r + 0.7152 * g + 0.0722 * b
                    count += 1
                }
                x += 2
            }
            y += 2
        }
        return count > 0 ? total / CGFloat(count) : 1
    }

    private func presentHomeSettingsOverlay(openAIProvider: Bool = false) {
        if let existing = homeSettingsOverlay {
            if openAIProvider { existing.openAIProviderRoute() }
            return
        }
        homeScreenView.dismissPopovers(animated: false)
        let overlay = SettingsModalOverlayView(frame: view.bounds)
        overlay.onDismiss = { [weak self, weak overlay] in
            overlay?.dismissAnimated {
                if self?.homeSettingsOverlay === overlay {
                    self?.homeSettingsOverlay = nil
                }
            }
        }
        overlay.onInteraction = { _, _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        // V187 (#10): "Vorlagen verwalten" closes Settings immediately and opens
        // "Mehr Vorlagen" straight in Edit mode (top-left green checkmark dismisses).
        overlay.onManageTemplates = { [weak self, weak overlay] in
            overlay?.removeFromSuperview()
            if self?.homeSettingsOverlay === overlay {
                self?.homeSettingsOverlay = nil
            }
            self?.presentHomeManageTemplatesOverlay()
        }
        overlay.onManageCoverTemplates = { [weak self, weak overlay] in
            overlay?.removeFromSuperview()
            if self?.homeSettingsOverlay === overlay {
                self?.homeSettingsOverlay = nil
            }
            self?.presentHomeManageCoverTemplatesOverlay()
        }
        // V235 (#3e): „Handschrift hinzufügen“ vom Home — Editor öffnen und den
        // Handschrift-Tab (echtes A4-Dokument) erzeugen + sofort aktivieren.
        overlay.onAddHandwriting = { [weak self, weak overlay] name in
            overlay?.removeFromSuperview()
            if self?.homeSettingsOverlay === overlay {
                self?.homeSettingsOverlay = nil
            }
            self?.createHandwritingFromHome(named: name)
        }
        // V235 (#3g): „Bearbeiten“ an einer fertigen Handschrift — Editor öffnen
        // und das Übungsdokument als oberen Tab laden.
        overlay.onOpenHandwritingDocument = { [weak self, weak overlay] documentID in
            overlay?.removeFromSuperview()
            if self?.homeSettingsOverlay === overlay {
                self?.homeSettingsOverlay = nil
            }
            guard let self else { return }
            if self.isShowingEditor {
                self.notebookView.openHandwritingDocument(documentID: documentID)
            } else {
                self.transitionHomeToEditor(from: nil) { [weak self] in
                    self?.notebookView.openHandwritingDocument(documentID: documentID)
                }
            }
        }
        rootView.addSubview(overlay)
        homeSettingsOverlay = overlay
        overlay.presentAnimated()
        if openAIProvider {
            overlay.openAIProviderRoute()
        }
    }

    private func presentHomeManageCoverTemplatesOverlay() {
        homeCoverTemplatesOverlay?.removeFromSuperview()
        let overlay = CoverTemplatesOverlayView(initialCover: CoverTemplateStore.shared.lastUsedCover)
        overlay.hostViewController = self
        overlay.onDismiss = { [weak self, weak overlay] in
            if self?.homeCoverTemplatesOverlay === overlay {
                self?.homeCoverTemplatesOverlay = nil
            }
        }
        overlay.frame = rootView.bounds
        // V213 (#6): „Seite" im Segment — zum Papierfenster wechseln.
        overlay.onSwitchToPaperSide = { [weak self, weak overlay] in
            overlay?.removeFromSuperview()
            if self?.homeCoverTemplatesOverlay === overlay {
                self?.homeCoverTemplatesOverlay = nil
            }
            self?.presentHomeManageTemplatesOverlay()
        }
        rootView.addSubview(overlay)
        homeCoverTemplatesOverlay = overlay
        overlay.startInDirectEditMode()
        overlay.presentAnimated()
    }

    private func presentHomeManageTemplatesOverlay() {
        homeMoreTemplatesOverlay?.removeFromSuperview()
        let overlay = MoreTemplatesOverlayView(initialTemplate: .defaultBlankA5)
        overlay.hostViewController = self
        overlay.onDismiss = { [weak self, weak overlay] in
            if self?.homeMoreTemplatesOverlay === overlay {
                self?.homeMoreTemplatesOverlay = nil
            }
        }
        overlay.onConfirm = { [weak self, weak overlay] _ in
            if self?.homeMoreTemplatesOverlay === overlay {
                self?.homeMoreTemplatesOverlay = nil
            }
        }
        overlay.frame = rootView.bounds
        homeMoreTemplatesOverlay = overlay
        overlay.startInDirectEditMode()
        overlay.presentAnimated(in: rootView)
    }

    /// V186 (#13): Dismisses every other open popover/sheet/modal across both Home and Editor,
    /// then presents the empty "Importieren" modal (closable strictly via its Liquid Glass `×`).
    private func presentShareImportModal(shareURL: URL?) {
        // 1. Dismiss Home popovers & Settings overlay.
        homeScreenView.dismissPopovers(animated: false)
        homeSettingsOverlay?.removeFromSuperview()
        homeSettingsOverlay = nil
        homeMoreTemplatesOverlay?.removeFromSuperview()
        homeMoreTemplatesOverlay = nil
        homeCoverTemplatesOverlay?.removeFromSuperview()
        homeCoverTemplatesOverlay = nil

        // 2. Dismiss any open Editor popovers, modals, sheets, or active text editor.
        notebookView.dismissAllModalsForExternalImport()

        // 3. Dismiss any UIKit presentedViewController (e.g. share sheet, alert, picker).
        if let presented = presentedViewController, !presented.isBeingDismissed {
            dismiss(animated: false)
        }

        // 4. Replace any existing import modal cleanly and bring it above everything.
        importModalOverlay?.removeFromSuperview()
        let modal = ImportModalOverlayView(frame: view.bounds)
        // V206 (#8d): „Aktuelles Dokument" ist nur in einem Dokument bedienbar — im
        // Hauptmenü abgedunkelt und nicht anklickbar.
        modal.isInDocument = homeScreenView.isHidden
        // V213 (#3): „programmiere den Button dass er klappt" — die Ausführung läuft über
        // die BESTEHENDEN Import-Systeme des Notebooks (PDF-Raster, .importedImage-Seiten,
        // insertNewPages/appendPages, Bild-Tool-Einfügen) + Apple-Lade-Spinner im Modal.
        modal.onImportRequest = { [weak self, weak modal] url, targetDocID, asImage, position in
            guard let self else {
                modal?.finishImport(success: false)
                return
            }
            // V218 (#3/#4): echter Fortschritt ins Lade-Fenster + echter Abbruch
            // über das rote Kreuz (`importCancelled`).
            self.notebookView.performShareImport(
                shareURL: url, targetDocumentID: targetDocID,
                asImage: asImage, position: position,
                progress: { frac, text in
                    modal?.updateImportProgress(frac, status: text)
                },
                isCancelled: {
                    modal?.importCancelled ?? false
                }
            ) { success in
                modal?.finishImport(success: success)
            }
        }
        modal.onDismiss = { [weak self, weak modal] in
            modal?.dismissAnimated {
                if self?.importModalOverlay === modal {
                    self?.importModalOverlay = nil
                }
            }
        }
        rootView.addSubview(modal)
        rootView.bringSubviewToFront(modal)
        importModalOverlay = modal
        modal.presentAnimated()
        // V204 (#8c): Spinner mittig + Share-Inhalt analysieren (PDF? Bilder? Ordner?).
        modal.beginShareAnalysis(shareURL: shareURL)
    }

    // V181 (#11): Keep side edges deferred for instant Apple Pencil delivery;
    // bottom edge closes on a single pull.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.left, .right] }
    override var prefersStatusBarHidden: Bool { false }
}

private struct NotebookSurface: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> NotebookHostViewController {
        NotebookHostViewController()
    }

    func updateUIViewController(_ uiViewController: NotebookHostViewController, context: Context) {}
}
