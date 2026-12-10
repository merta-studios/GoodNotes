import UIKit
import Foundation

extension Notification.Name {
    /// V200 (#17): a freshly created window must open this document.
    static let goodNotesOpenDocumentInThisWindow =
        Notification.Name("de.mertastudios.goodnotes.openDocumentInThisWindow")
}

/// V200 (#17): "In neuem Fenster öffnen" now really asks iPadOS for a second window.
///
/// The menu rows used to be inert (`action: nil` in the sidebar page menu, a no-op handler in the
/// tab menu). This hands iPadOS an `NSUserActivity` that carries **only the document ID**; the
/// `WindowGroup` picks it up via `.onContinueUserActivity`, and the freshly created window opens
/// that document through the normal lazy path.
///
/// The activity is consumed *once*: `continue(activity:)` stores the ID as pending and posts a
/// notification. Because a brand-new scene may still be building its view hierarchy when the
/// notification fires, the host also drains `takePendingDocument()` when it appears.
enum AppWindowOpener {
    static let openDocumentActivity = "de.mertastudios.goodnotes.openDocument"
    static let documentIDKey = "documentID"
    /// V210 (#17): optional 1-based page so "Seite in neuem Fenster öffnen" shows THE page.
    static let pageKey = "page"

    /// Set once when iPadOS continues the activity, consumed by whichever window comes up next.
    private static var pendingDocumentID: UUID?
    private static var pendingPageNumber: Int?

    private static let lock = NSLock()

    static func notePendingDocument(_ id: UUID, page: Int? = nil) {
        lock.lock()
        pendingDocumentID = id
        pendingPageNumber = page
        lock.unlock()
    }

    static func takePendingDocument() -> UUID? {
        lock.lock()
        let id = pendingDocumentID
        pendingDocumentID = nil
        lock.unlock()
        return id
    }

    /// V210 (#17): the page that came with the activity (1-based), consumed with the document.
    static func takePendingPage() -> Int? {
        lock.lock()
        let page = pendingPageNumber
        pendingPageNumber = nil
        lock.unlock()
        return page
    }

    /// Called from `.onContinueUserActivity` while the new scene is being created.
    static func adopt(activity: NSUserActivity) {
        guard activity.activityType == openDocumentActivity,
              let raw = activity.userInfo?[documentIDKey] as? String,
              let id = UUID(uuidString: raw) else { return }
        notePendingDocument(id, page: activity.userInfo?[pageKey] as? Int)
        NotificationCenter.default.post(name: .goodNotesOpenDocumentInThisWindow, object: id)
    }

    /// Asks iPadOS for a NEW window showing `documentID`.
    /// Returns `false` on devices without multi-window support (iPhone) so the caller can fall
    /// back to opening the document in the current window instead of doing nothing.
    @discardableResult
    static func openDocumentInNewWindow(_ documentID: UUID, page: Int? = nil) -> Bool {
        let idiom = UIDevice.current.userInterfaceIdiom
        guard idiom == .pad || idiom == .mac else { return false }
        guard UIApplication.shared.supportsMultipleScenes else { return false }

        let activity = NSUserActivity(activityType: openDocumentActivity)
        activity.title = DocumentLibraryStore.shared.document(withID: documentID)?.name
        var userInfo: [String: Any] = [documentIDKey: documentID.uuidString]
        if let page { userInfo[pageKey] = page }
        activity.userInfo = userInfo
        activity.isEligibleForPrediction = false
        activity.isEligibleForHandoff = false
        activity.isEligibleForSearch = false
        activity.targetContentIdentifier = documentID.uuidString

        // Xcode 26: the type was renamed into the `UIWindowScene` namespace
        // (`UIWindowSceneActivationRequestOptions` no longer exists). The default placement
        // opens the new window side-by-side in Stage Manager, which is exactly what we want.
        let options = UIWindowScene.ActivationRequestOptions()

        UIApplication.shared.requestSceneSessionActivation(
            nil, userActivity: activity, options: options, errorHandler: { _ in })
        return true
    }
}
