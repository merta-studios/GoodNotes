import UIKit

enum StylusInputMode: String, CaseIterable {
    case applePencil = "applePencil"
    case otherStylus = "otherStylus"

    var displayTitle: String {
        switch self {
        case .applePencil: return "Apple Pencil"
        case .otherStylus: return "Anderer Stift"
        }
    }
}

enum ExportFormatOption: String, CaseIterable {
    case pdf = "pdf"
    case image = "image"
    case goodnotes = "goodnotes"
    case goodnotesAdvanced = "goodnotesAdvanced"

    var title: String {
        switch self {
        case .pdf: return "PDF"
        case .image: return "Bild"
        case .goodnotes: return "GoodNotes"
        case .goodnotesAdvanced: return "GoodNotes Advanced"
        }
    }

    var symbolName: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .goodnotes: return "doc.on.doc"
        case .goodnotesAdvanced: return "doc.badge.gearshape"
        }
    }
}

/// App-wide persisted preferences shared across all documents and future Home screen.
final class AppSettingsStore {
    static let shared = AppSettingsStore()
    static let didChangeNotification = Notification.Name("AppSettingsStoreDidChange")

    private enum Keys {
        static let lassoPencilProRotation = "goodnotes.pencilRotationEnabled"
        static let stylusInputMode = "goodnotes.settings.stylusInputMode"
        static let selectedExportFormat = "goodnotes.export.selectedFormat"
    }

    private let defaults: UserDefaults

    var lassoPencilProRotationEnabled: Bool {
        didSet {
            guard oldValue != lassoPencilProRotationEnabled else { return }
            defaults.set(lassoPencilProRotationEnabled, forKey: Keys.lassoPencilProRotation)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var stylusInputMode: StylusInputMode {
        didSet {
            guard oldValue != stylusInputMode else { return }
            defaults.set(stylusInputMode.rawValue, forKey: Keys.stylusInputMode)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var selectedExportFormat: ExportFormatOption {
        didSet {
            guard oldValue != selectedExportFormat else { return }
            defaults.set(selectedExportFormat.rawValue, forKey: Keys.selectedExportFormat)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.lassoPencilProRotation) == nil {
            self.lassoPencilProRotationEnabled = true
        } else {
            self.lassoPencilProRotationEnabled = defaults.bool(forKey: Keys.lassoPencilProRotation)
        }
        if let raw = defaults.string(forKey: Keys.stylusInputMode),
           let mode = StylusInputMode(rawValue: raw) {
            self.stylusInputMode = mode
        } else {
            self.stylusInputMode = .otherStylus
        }
        if let rawFmt = defaults.string(forKey: Keys.selectedExportFormat),
           let fmt = ExportFormatOption(rawValue: rawFmt) {
            self.selectedExportFormat = fmt
        } else {
            self.selectedExportFormat = .pdf
        }
    }

    /// Automatically switches `stylusInputMode` to `.applePencil` as soon as Apple Pencil input is detected.
    func recordApplePencilInputIfNeeded() {
        guard stylusInputMode != .applePencil else { return }
        stylusInputMode = .applePencil
    }
}
