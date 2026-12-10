import SwiftUI
import UIKit

extension Notification.Name {
    static let goodNotesIncomingShareURL = Notification.Name("de.mertastudios.goodnotes.incomingShareURL")
}

@main
struct GoodNotesBetaV217App: App {
    init() {
        // V190 (#13) / V191 (#13): Warm only the lightweight metadata index & tab list on startup
        // (NEVER preloads all documents/pages so 1,000+ docs × 1,000+ pages start instantaneously).
        _ = DocumentLibraryStore.shared
    }

    var body: some Scene {
        WindowGroup {
            NotebookSurface()
                .ignoresSafeArea()
                .onContinueUserActivity(AppWindowOpener.openDocumentActivity) { activity in
                    // V200 (#17): iPadOS just created a SECOND window for "In neuem Fenster öffnen".
                    AppWindowOpener.adopt(activity: activity)
                }
                .onOpenURL { url in
                    // V186 (#13): Entering via iOS Share Sheet / "In App öffnen" opens the empty
                    // "Importieren" modal and closes any other open windows/modals.
                    NotificationCenter.default.post(name: .goodNotesIncomingShareURL, object: url)
                }
        }
    }
}

/// Hosts `HomeScreenView` and `NotebookView` inside a single UIViewController.
/// App starts on the Home Screen ("GoodNotes Advanced"); the live `NotebookView`
/// stays resident in memory when navigating back Home so all open tabs remain untouched.
/// Defers horizontal screen-edge gestures so iPadOS delivers Apple Pencil contact immediately (V88 #9).
private final class NotebookHostViewController: UIViewController {
    private let rootView = UIView(frame: .zero)
    private let homeScreenView = HomeScreenView(frame: .zero)
    private let editorClipContainer = UIView(frame: .zero)
    private let notebookView = NotebookView(frame: .zero)
    private weak var homeSettingsOverlay: SettingsModalOverlayView?
    private weak var homeMoreTemplatesOverlay: MoreTemplatesOverlayView?
    private weak var homeCoverTemplatesOverlay: CoverTemplatesOverlayView?
    /// V199 (#14): Papierkorb window.
    private weak var homeTrashOverlay: TrashOverlayView?
    private weak var importModalOverlay: ImportModalOverlayView?
    private var shareURLObserver: NSObjectProtocol?
    /// V200 (#17): observer for a document handed to this brand-new window.
    private var newWindowDocumentObserver: NSObjectProtocol?
    /// V200 (#17): true while this window is still adopting its initial document.
    private var isAdoptingInitialWindowDocument = false
    private var isShowingEditor = false
    private var isTransitioning = false
    private var hasPlayedInitialHomeAnimation = false

    deinit {
        if let shareURLObserver {
            NotificationCenter.default.removeObserver(shareURLObserver)
        }
        if let newWindowDocumentObserver {
            NotificationCenter.default.removeObserver(newWindowDocumentObserver)
        }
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

        notebookView.hostViewController = self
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
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.presentShareImportModal()
            }
        }
        // V200 (#17): this window was just created for "In neuem Fenster öffnen".
        newWindowDocumentObserver = NotificationCenter.default.addObserver(
            forName: .goodNotesOpenDocumentInThisWindow,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor [weak self] in
                guard let id = note.object as? UUID else { return }
                self?.openDocumentInThisFreshWindow(id)
            }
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
        homeTrashOverlay?.frame = b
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

        notebookView.openDocument(id: id, preloadedPages: nil) { [weak self] in
            finished = true
            spinnerWork.cancel()
            guard let self else { return }
            self.hideHomeLoadingSpinner()
            self.rootView.isUserInteractionEnabled = true
            self.transitionHomeToEditor(from: sourceView)
        }
    }

    /// V200 (#17): a freshly created window posts the document *before* its view hierarchy is
    /// ready. Drain whatever is still pending the moment this window actually appears.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let pending = AppWindowOpener.takePendingDocument() {
            openDocumentInThisFreshWindow(pending)
        }
    }

    /// Opens a document that was handed to this window at creation time, skipping the Home zoom
    /// animation (there is no Home card to zoom out of in a fresh window).
    private func openDocumentInThisFreshWindow(_ id: UUID) {
        guard !isShowingEditor, !isTransitioning, !isAdoptingInitialWindowDocument else { return }
        guard DocumentLibraryStore.shared.document(withID: id) != nil else { return }
        // Only the window that received the activity may consume it.
        _ = AppWindowOpener.takePendingDocument()
        // V210 (#17): the activity may carry THE page — jump there once the document is ready.
        let oneBasedPage = AppWindowOpener.takePendingPage()
        isAdoptingInitialWindowDocument = true
        rootView.isUserInteractionEnabled = false
        showHomeLoadingSpinner()
        notebookView.openDocument(id: id, preloadedPages: nil) { [weak self] in
            guard let self else { return }
            if let oneBasedPage {
                self.notebookView.goToPage(oneBased: oneBasedPage)
            }
            self.isAdoptingInitialWindowDocument = false
            self.hideHomeLoadingSpinner()
            self.rootView.isUserInteractionEnabled = true
            self.transitionHomeToEditor(from: nil)
        }
    }

    // MARK: - V185 / V186 / V190: Home <-> Editor Zoom Transitions

    /// Opens the Editor by zooming out of the tapped notebook preview card (or screen center if nil).
    private func transitionHomeToEditor(from sourceView: UIView?) {
        guard !isTransitioning, !isShowingEditor else { return }
        let full = view.bounds
        guard full.width > 1, full.height > 1 else { return }
        isTransitioning = true
        isShowingEditor = true

        homeScreenView.dismissPopovers(animated: false)
        homeSettingsOverlay?.removeFromSuperview()
        homeSettingsOverlay = nil
        homeTrashOverlay?.removeFromSuperview()
        homeTrashOverlay = nil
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

        homeScreenView.layer.removeAllAnimations()
        editorClipContainer.layer.removeAllAnimations()
        notebookView.layer.removeAllAnimations()

        homeScreenView.frame = full
        homeScreenView.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        homeScreenView.alpha = 0
        homeScreenView.isHidden = false
        homeScreenView.resetFilterToDefault()
        homeScreenView.layoutIfNeeded()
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

    private func presentHomeSettingsOverlay() {
        guard homeSettingsOverlay == nil else { return }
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
        // V199 (#13): Papierkorb opens from Settings → Anderes.
        overlay.onOpenTrash = { [weak self] in
            self?.homeSettingsOverlay?.removeFromSuperview()
            self?.homeSettingsOverlay = nil
            self?.presentTrashOverlay()
        }
        // V199 (#13): Hilfe → "Alle Dokumente löschen".
        overlay.onDeleteAllDocuments = { [weak self] in
            // V199 (#13): Deletes every notebook AND every folder, then lets Home rebuild from
            // the (now empty) library store via its normal change notification.
            _ = self
            HomeFolderStore.shared.deleteAllFolders()
            DocumentLibraryStore.shared.deleteAllDocumentsAndFolders(sourceWindowID: nil)
        }
        rootView.addSubview(overlay)
        homeSettingsOverlay = overlay
        overlay.presentAnimated()
    }

    /// V199 (#14): Papierkorb window (grid, actions, „…"-menu).
    private func presentTrashOverlay() {
        homeTrashOverlay?.removeFromSuperview()
        let overlay = TrashOverlayView(frame: rootView.bounds)
        overlay.onDismiss = { [weak self, weak overlay] in
            overlay?.dismissAnimated {
                if self?.homeTrashOverlay === overlay { self?.homeTrashOverlay = nil }
            }
        }
        overlay.onInteraction = { _, _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        rootView.addSubview(overlay)
        homeTrashOverlay = overlay
        overlay.presentAnimated(in: rootView)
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
    private func presentShareImportModal() {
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
