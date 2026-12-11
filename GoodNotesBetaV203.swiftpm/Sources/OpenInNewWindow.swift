import UIKit

/// V203 (#5d): "In neuem Fenster öffnen" — REALLY programmed iPadOS multi-window
/// ("ein neues, kleineres App-Fenster"), everywhere the option exists. Requests a brand
/// new app scene via `requestSceneSessionActivation` and carries the document/page to
/// open in an `NSUserActivity` the new window picks up via `onContinueUserActivity`.
enum OpenInNewWindow {
    static let activityType = "de.mertastudios.goodnotes.openInNewWindow"
    static let documentIDKey = "documentID"
    static let pageIndexKey = "pageIndex"

    /// Opens a fresh iPadOS window of the app. `documentID == nil` opens on the Home screen.
    @discardableResult
    static func request(documentID: UUID?, pageIndex: Int? = nil) -> Bool {
        let activity = NSUserActivity(activityType: activityType)
        activity.isEligibleForHandoff = false
        activity.isEligibleForSearch = false
        var info: [String: Any] = [:]
        if let documentID { info[documentIDKey] = documentID.uuidString }
        if let pageIndex { info[pageIndexKey] = pageIndex }
        activity.userInfo = info
        var failed = false
        UIApplication.shared.requestSceneSessionActivation(
            nil,
            userActivity: activity,
            options: nil,
            errorHandler: { _ in failed = true }
        )
        return !failed
    }
}
