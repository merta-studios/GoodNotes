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

enum StylusSensitivity: String, CaseIterable {
    case low = "low"
    case medium = "medium"
    case high = "high"

    var title: String {
        switch self {
        case .low: return "Niedrig"
        case .medium: return "Mittel"
        case .high: return "Hoch"
        }
    }

    /// Force response exponent applied to pressure-sensitive pens (< 1.0 makes light strokes fuller).
    var forceGamma: Double {
        switch self {
        case .low: return 1.35
        case .medium: return 1.0
        case .high: return 0.68
        }
    }

    /// V186 (#7) / V187 (#5): Capacitive stylus radius thresholds calibrated to real iPadOS
    /// quantized digitizer radii (~5.09 / 10.17 / 15.26 / 20.35 / 25.43 pt).
    /// Affordable ~10 EUR rubber-, mesh-, and disc-tip styli frequently report 15–22 pt
    /// (sometimes 25.4 pt on firm tilt), while resting palms exceed 30+ pt.
    var maxCapacitiveStylusRadius: CGFloat {
        switch self {
        case .low: return 32.0
        case .medium: return 40.0
        case .high: return 48.0
        }
    }

    /// V189 (#1): Palm rejection radius threshold paired with sensitivity so normal fingers
    /// and capacitive styli (14–34 pt) draw freely on paper while resting palms/heels of hand
    /// (~38–95+ pt) are reliably rejected.
    var minCapacitivePalmRadius: CGFloat {
        switch self {
        case .low: return 36.0
        case .medium: return 41.0
        case .high: return 48.0
        }
    }
}

enum PencilActionOption: String, CaseIterable {
    case none = "none"
    case switchEraserAndLastTool = "switchEraserAndLastTool"
    case switchLassoAndLastTool = "switchLassoAndLastTool"
    case undo = "undo"
    case showToolPalette = "showToolPalette"

    var title: String {
        switch self {
        case .none: return "Keine Aktion"
        case .switchEraserAndLastTool: return "Zwischen Radierer und letztem Werkzeug wechseln"
        case .switchLassoAndLastTool: return "Zwischen Lasso und letztem Werkzeug wechseln"
        case .undo: return "Rückgängig"
        case .showToolPalette: return "Werkzeugpalette einblenden"
        }
    }

    var shortTitle: String {
        switch self {
        case .none: return "Keine Aktion"
        case .switchEraserAndLastTool: return "Radierer"
        case .switchLassoAndLastTool: return "Lasso"
        case .undo: return "Rückgängig"
        case .showToolPalette: return "Werkzeugpalette"
        }
    }

    static func migrateLegacyDoubleTap(_ raw: String) -> PencilActionOption? {
        if let direct = PencilActionOption(rawValue: raw) { return direct }
        switch raw {
        case "switchEraser": return .switchEraserAndLastTool
        case "switchLastTool": return .switchLassoAndLastTool
        case "off": return PencilActionOption.none
        default: return nil
        }
    }
}

/// V242 (#4d): Zusammendrücken UND HALTEN (ab ~0,45 s) — separate Aktion
/// neben dem einmaligen Zusammendrücken (`PencilActionOption`).
enum PencilSqueezeHoldOption: String, CaseIterable {
    case none = "none"
    case movePage = "movePage"
    case useLasso = "useLasso"

    var title: String {
        switch self {
        case .none: return "Keine Aktion"
        case .movePage: return "Seite verschieben"
        case .useLasso: return "Lasso benutzen"
        }
    }

    var shortTitle: String {
        switch self {
        case .none: return "Keine Aktion"
        case .movePage: return "Seite verschieben"
        case .useLasso: return "Lasso benutzen"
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

    var accentColor: UIColor {
        switch self {
        case .pdf: return .systemRed
        case .image: return UIColor(red: 0.90, green: 0.66, blue: 0.04, alpha: 1)
        case .goodnotes: return .systemBlue
        case .goodnotesAdvanced: return AppTheme.penSelection
        }
    }
}

enum Bar2NormalTool: String, CaseIterable, Codable {
    case pen
    case eraser
    case text
    case stickers
    case images
    case forms
    case note
    case laser

    static let defaultOrder: [Bar2NormalTool] = [
        .pen, .eraser, .text, .stickers, .images, .forms, .note, .laser
    ]

    var title: String {
        switch self {
        case .pen: return "Stift"
        case .eraser: return "Radierer"
        case .text: return "Text"
        case .stickers: return "Objekte"
        case .images: return "Bilder"
        case .forms: return "Formen"
        case .note: return "Notizzettel"
        case .laser: return "Laserpointer"
        }
    }

    var assetName: String {
        switch self {
        case .pen: return "BWPen"
        case .eraser: return "BWEraser"
        case .text: return "BWText"
        case .stickers: return "BWSticker"
        case .images: return "BWImages"
        case .forms: return "BWFormsTool"
        case .note: return "BWNote"
        case .laser: return "BWLaser"
        }
    }
}

enum Bar2AccessoryTool: String, CaseIterable, Codable {
    case zoomView
    case ruler
    case table
    case timer

    static let defaultOrder: [Bar2AccessoryTool] = [
        .zoomView, .ruler, .table, .timer
    ]

    var title: String {
        switch self {
        case .zoomView: return "Zoomansicht"
        case .ruler: return "Lineal"
        case .table: return "Tabelle"
        case .timer: return "Zeitmesser"
        }
    }

    var assetName: String {
        switch self {
        case .zoomView: return "B09ZoomView"
        case .ruler: return "G12Ruler"
        case .table: return "B01Table"
        case .timer: return "G12Timer"
        }
    }
}

/// Discriminates capacitive third-party styli, human fingers, and palms when
/// Apple Pencil is not active (`stylusInputMode == .otherStylus`) and all
/// touch events arrive from UIKit as `.direct`.
enum DirectTouchRole {
    case stylus
    case finger
    case palm
}

enum CapacitiveTouchClassifier {
    /// Touch radius threshold (in pt) below which a single `.direct` touch is
    /// treated as a fine-tip capacitive/third-party stylus instead of a finger.
    static var maxStylusRadius: CGFloat {
        AppSettingsStore.shared.stylusSensitivity.maxCapacitiveStylusRadius
    }
    /// Touch radius threshold (in pt) at or above which a `.direct` contact is
    /// treated as a palm / heel of hand and rejected from both drawing and panning.
    static var minPalmRadius: CGFloat {
        AppSettingsStore.shared.stylusSensitivity.minCapacitivePalmRadius
    }

    static func classify(_ touch: UITouch,
                         allTouches: Set<UITouch>? = nil,
                         activeStylusTouch: UITouch? = nil,
                         isOnPaper: Bool = true) -> DirectTouchRole {
        if touch.type == .pencil { return .stylus }
        guard AppSettingsStore.shared.stylusInputMode == .otherStylus else {
            return .finger
        }
        let palmR = minPalmRadius
        let radius = touch.majorRadius
        let effectiveLowerBound = max(0, radius - touch.majorRadiusTolerance)
        let isClearlyPalm = radius >= palmR || effectiveLowerBound >= palmR - 4.0
        if isClearlyPalm {
            return .palm
        }
        // V191 (#1): Check multi-touch FIRST! Whenever 2+ non-palm fingers are active
        // simultaneously (even if finger 1 landed milliseconds earlier as `activeStylusTouch`),
        // BOTH touches are ALWAYS `.finger` so 2-finger pinch zoom & pan work effortlessly.
        let activeNonPalmCount = (allTouches ?? [touch]).filter { t in
            t.type == .direct &&
            t.phase != .ended && t.phase != .cancelled &&
            t.majorRadius < palmR &&
            max(0, t.majorRadius - t.majorRadiusTolerance) < palmR - 4.0
        }.count
        if activeNonPalmCount >= 2 {
            return .finger
        }
        if let activeStylusTouch, activeStylusTouch === touch {
            return .stylus
        }
        // V191 (#1): When `allTouches == nil` (e.g. `gestureRecognizer(_:shouldReceive:)`),
        // a normal-radius second touch arriving while a single finger stroke just started
        // MUST be treated as `.finger` (never `.palm`!), otherwise `ownedPinch`/`ownedPan`
        // reject the second finger before 2-finger zoom can ever begin!
        if activeStylusTouch != nil {
            if allTouches == nil {
                return .finger
            }
            // Only reject truly broad resting palm contacts as `.palm`; normal fingertips = `.finger`.
            return (radius >= palmR * 0.92) ? .palm : .finger
        }
        // V189 (#1): When NO Apple Pencil is paired (`.otherStylus`), a single non-palm finger
        // ON THE PAPER behaves like Apple Pencil (stylus input), and OUTSIDE the paper behaves
        // like a normal finger!
        return isOnPaper ? .stylus : .finger
    }

    static func isStylusOrPencil(_ touch: UITouch,
                                 allTouches: Set<UITouch>? = nil,
                                 activeStylusTouch: UITouch? = nil) -> Bool {
        if touch.type == .pencil { return true }
        return classify(touch, allTouches: allTouches, activeStylusTouch: activeStylusTouch) == .stylus
    }

    static func isPalm(_ touch: UITouch,
                       allTouches: Set<UITouch>? = nil,
                       activeStylusTouch: UITouch? = nil) -> Bool {
        guard touch.type == .direct,
              AppSettingsStore.shared.stylusInputMode == .otherStylus else {
            return false
        }
        return classify(touch, allTouches: allTouches, activeStylusTouch: activeStylusTouch) == .palm
    }
}

/// App-wide persisted preferences shared across all documents and future Home screen.
final class AppSettingsStore {
    static let shared = AppSettingsStore()
    static let didChangeNotification = Notification.Name("AppSettingsStoreDidChange")
    static let toolbarLayoutDidChangeNotification = Notification.Name("AppSettingsStoreToolbarLayoutDidChange")
    static let squeezeLayoutDidChangeNotification = Notification.Name("AppSettingsStoreSqueezeLayoutDidChange")
    static let didResetAllSettingsNotification = Notification.Name("AppSettingsStoreDidResetAllSettings")
    static let penToolsLayoutDidChangeNotification = Notification.Name("AppSettingsStorePenToolsLayoutDidChange")

    private enum Keys {
        static let lassoPencilProRotation = "goodnotes.pencilRotationEnabled"
        /// V235 (#3h): „Animierte Umrandung“ — Lasso-Umriss läuft nach dem
        /// Loslassen (Standard: AUS).
        static let lassoAnimatedOutline = "goodnotes.settings.lassoAnimatedOutline"
        static let stylusInputMode = "goodnotes.settings.stylusInputMode"
        static let stylusSensitivity = "goodnotes.settings.stylusSensitivity"
        static let pencilHoverToolPreviewEnabled = "goodnotes.settings.pencilHoverToolPreviewEnabled"
        // V198 (#7): hover-preview reveal delay after lifting a stroke (0=Sofort … 5=1s, 6=Erst beim erneuten Hovern).
        static let pencilHoverRevealDelayIndex = "goodnotes.settings.pencilHoverRevealDelayIndex.v198"
        // V198 (#7): translucent hover stroke previews for pen/DrawShape/forms (default OFF).
        static let pencilHoverPreviewTranslucent = "goodnotes.settings.pencilHoverPreviewTranslucent.v198"
        static let pencilDoubleTapAction = "goodnotes.settings.pencilDoubleTapAction"
        static let pencilProSqueezeAction = "goodnotes.settings.pencilProSqueezeAction"
        static let pencilProSqueezeHoldAction = "goodnotes.settings.pencilProSqueezeHoldAction"
        static let selectedExportFormat = "goodnotes.export.selectedFormat"
        static let exportKeepTemplate = "goodnotes.export.keepTemplate"
        // V189 (#15): Reset persisted default to `false` ("Als Zip-Datei" off by default).
        static let exportImageAsZip = "goodnotes.export.imageAsZip.v189"
        static let visibleNormalTools = "goodnotes.toolbar.visibleNormalTools"
        static let visibleAccessoryTools = "goodnotes.toolbar.visibleAccessoryTools"
        static let visibleSqueezeTools = "goodnotes.squeeze.visibleTools"
        static let pencilProHapticsEnabled = "goodnotes.settings.pencilProHapticsEnabled"
        static let pencilProShadowEnabled = "goodnotes.settings.pencilProShadowEnabled"
        static let visiblePenTools = "goodnotes.pen.visibleTools"
        static let pullToAddPage = "goodnotes.settings.pullToAddPage"
    }

    private let defaults: UserDefaults

    var lassoPencilProRotationEnabled: Bool {
        didSet {
            guard oldValue != lassoPencilProRotationEnabled else { return }
            defaults.set(lassoPencilProRotationEnabled, forKey: Keys.lassoPencilProRotation)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// V235 (#3h): Animierte Lasso-Umrandung (laufende Strichphase nach dem
    /// Loslassen). Standard AUS — die Umrandung bleibt ruhig statisch.
    var lassoAnimatedOutlineEnabled: Bool {
        didSet {
            guard oldValue != lassoAnimatedOutlineEnabled else { return }
            defaults.set(lassoAnimatedOutlineEnabled, forKey: Keys.lassoAnimatedOutline)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var stylusSensitivity: StylusSensitivity {
        didSet {
            guard oldValue != stylusSensitivity else { return }
            defaults.set(stylusSensitivity.rawValue, forKey: Keys.stylusSensitivity)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var pencilHoverToolPreviewEnabled: Bool {
        didSet {
            guard oldValue != pencilHoverToolPreviewEnabled else { return }
            defaults.set(pencilHoverToolPreviewEnabled, forKey: Keys.pencilHoverToolPreviewEnabled)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// V198 (#7): when the hover stroke preview reappears after lifting a stroke.
    /// 0 = Sofort, 1 = 0,1 s, 2 = 0,25 s, 3 = 0,5 s, 4 = 0,75 s, 5 = 1 s,
    /// 6 = „Erst beim erneuten Hovern“ (Pencil must leave tracking range first).
    var pencilHoverRevealDelayIndex: Int {
        didSet {
            let clamped = min(6, max(0, pencilHoverRevealDelayIndex))
            if clamped != pencilHoverRevealDelayIndex { pencilHoverRevealDelayIndex = clamped; return }
            guard oldValue != pencilHoverRevealDelayIndex else { return }
            defaults.set(pencilHoverRevealDelayIndex, forKey: Keys.pencilHoverRevealDelayIndex)
            // V201 (#7): deliberately NO `didChangeNotification` — the continuous slider
            // posted one per snap, the settings panel rebuilt itself mid-drag and the
            // `syncFromStore` round-trip yanked the knob ("springt bei jedem Einrasten
            // kurz weg"). Consumers read this value lazily at hover time.
        }
    }

    /// V198 (#7): main pen / DrawShape / forms tool get HALF-TRANSPARENT hover previews.
    var pencilHoverPreviewTranslucent: Bool {
        didSet {
            guard oldValue != pencilHoverPreviewTranslucent else { return }
            defaults.set(pencilHoverPreviewTranslucent, forKey: Keys.pencilHoverPreviewTranslucent)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var pencilDoubleTapAction: PencilActionOption {
        didSet {
            guard oldValue != pencilDoubleTapAction else { return }
            defaults.set(pencilDoubleTapAction.rawValue, forKey: Keys.pencilDoubleTapAction)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var pencilProSqueezeAction: PencilActionOption {
        didSet {
            guard oldValue != pencilProSqueezeAction else { return }
            defaults.set(pencilProSqueezeAction.rawValue, forKey: Keys.pencilProSqueezeAction)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// V242 (#4d): Aktion beim Zusammendrücken UND HALTEN (~0,45 s).
    var pencilProSqueezeHoldAction: PencilSqueezeHoldOption {
        didSet {
            guard oldValue != pencilProSqueezeHoldAction else { return }
            defaults.set(pencilProSqueezeHoldAction.rawValue, forKey: Keys.pencilProSqueezeHoldAction)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var pencilProHapticsEnabled: Bool {
        didSet {
            guard oldValue != pencilProHapticsEnabled else { return }
            defaults.set(pencilProHapticsEnabled, forKey: Keys.pencilProHapticsEnabled)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var pencilProShadowEnabled: Bool {
        didSet {
            guard oldValue != pencilProShadowEnabled else { return }
            defaults.set(pencilProShadowEnabled, forKey: Keys.pencilProShadowEnabled)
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

    var isApplePencilConnected: Bool {
        stylusInputMode == .applePencil
    }

    var selectedExportFormat: ExportFormatOption {
        didSet {
            guard oldValue != selectedExportFormat else { return }
            defaults.set(selectedExportFormat.rawValue, forKey: Keys.selectedExportFormat)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// V190 (#7): Export options are intentionally NEVER persisted (always reset to defaults).
    var exportKeepTemplate: Bool = true

    /// V190 (#7): Export options are intentionally NEVER persisted (always reset to defaults).
    var exportImageAsZip: Bool = false

    private(set) var visibleNormalTools: [Bar2NormalTool]
    private(set) var visibleAccessoryTools: [Bar2AccessoryTool]
    private(set) var visibleSqueezeTools: [SqueezeTool]
    private(set) var visiblePenTools: [PenFamily]
    /// V182 (#11): Kombinierte Option „Ziehen, um Seite hinzuzufügen“ (Standard: AUS).
    private(set) var pullToAddPageEnabled: Bool

    var removedNormalTools: [Bar2NormalTool] {
        Bar2NormalTool.defaultOrder.filter { !visibleNormalTools.contains($0) }
    }

    var removedAccessoryTools: [Bar2AccessoryTool] {
        Bar2AccessoryTool.defaultOrder.filter { !visibleAccessoryTools.contains($0) }
    }

    var removedSqueezeTools: [SqueezeTool] {
        SqueezeTool.allCases.filter { !visibleSqueezeTools.contains($0) }
    }

    var removedPenTools: [PenFamily] {
        PenFamily.allCases.filter { !visiblePenTools.contains($0) }
    }

    var isPenToolsDefault: Bool {
        visiblePenTools == PenFamily.allCases
    }

    var isToolbarDefault: Bool {
        visibleNormalTools == Bar2NormalTool.defaultOrder &&
        visibleAccessoryTools == Bar2AccessoryTool.defaultOrder
    }

    var isSqueezeDefault: Bool {
        visibleSqueezeTools == SqueezeTool.allCases
    }

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.lassoPencilProRotation) == nil {
            self.lassoPencilProRotationEnabled = true
        } else {
            self.lassoPencilProRotationEnabled = defaults.bool(forKey: Keys.lassoPencilProRotation)
        }
        // V235 (#3h): Standard AUS.
        self.lassoAnimatedOutlineEnabled = defaults.bool(forKey: Keys.lassoAnimatedOutline)
        if let rawSens = defaults.string(forKey: Keys.stylusSensitivity),
           let sens = StylusSensitivity(rawValue: rawSens) {
            self.stylusSensitivity = sens
        } else {
            self.stylusSensitivity = .medium
        }
        self.pencilHoverToolPreviewEnabled = defaults.object(forKey: Keys.pencilHoverToolPreviewEnabled) == nil
            ? true : defaults.bool(forKey: Keys.pencilHoverToolPreviewEnabled)
        // V198 (#7): delay index 0 = „Sofort“ (today's behavior) + translucent previews OFF.
        self.pencilHoverRevealDelayIndex = defaults.object(forKey: Keys.pencilHoverRevealDelayIndex) == nil
            ? 0 : defaults.integer(forKey: Keys.pencilHoverRevealDelayIndex)
        self.pencilHoverPreviewTranslucent = defaults.bool(forKey: Keys.pencilHoverPreviewTranslucent)
        if let rawDT = defaults.string(forKey: Keys.pencilDoubleTapAction),
           let dt = PencilActionOption.migrateLegacyDoubleTap(rawDT) {
            self.pencilDoubleTapAction = dt
        } else {
            self.pencilDoubleTapAction = .switchEraserAndLastTool
        }
        if let rawSq = defaults.string(forKey: Keys.pencilProSqueezeAction),
           let sq = PencilActionOption(rawValue: rawSq) {
            self.pencilProSqueezeAction = sq
        } else {
            self.pencilProSqueezeAction = .showToolPalette
        }
        if let rawHold = defaults.string(forKey: Keys.pencilProSqueezeHoldAction),
           let hold = PencilSqueezeHoldOption(rawValue: rawHold) {
            self.pencilProSqueezeHoldAction = hold
        } else {
            self.pencilProSqueezeHoldAction = .none
        }
        self.pencilProHapticsEnabled = defaults.object(forKey: Keys.pencilProHapticsEnabled) == nil
            ? true : defaults.bool(forKey: Keys.pencilProHapticsEnabled)
        self.pencilProShadowEnabled = defaults.object(forKey: Keys.pencilProShadowEnabled) == nil
            ? true : defaults.bool(forKey: Keys.pencilProShadowEnabled)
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
        self.exportKeepTemplate = true
        self.exportImageAsZip = false
        defaults.removeObject(forKey: Keys.exportKeepTemplate)
        defaults.removeObject(forKey: Keys.exportImageAsZip)
        if let rawTools = defaults.stringArray(forKey: Keys.visibleNormalTools) {
            var seen = Set<Bar2NormalTool>()
            let parsed = rawTools.compactMap { Bar2NormalTool(rawValue: $0) }.filter { seen.insert($0).inserted }
            self.visibleNormalTools = parsed.isEmpty ? Bar2NormalTool.defaultOrder : parsed
        } else {
            self.visibleNormalTools = Bar2NormalTool.defaultOrder
        }
        if let rawAcc = defaults.stringArray(forKey: Keys.visibleAccessoryTools) {
            var seen = Set<Bar2AccessoryTool>()
            self.visibleAccessoryTools = rawAcc.compactMap { Bar2AccessoryTool(rawValue: $0) }.filter { seen.insert($0).inserted }
        } else {
            self.visibleAccessoryTools = Bar2AccessoryTool.defaultOrder
        }
        if let rawSqz = defaults.stringArray(forKey: Keys.visibleSqueezeTools) {
            var seen = Set<SqueezeTool>()
            let parsed = rawSqz.compactMap { SqueezeTool(rawValue: $0) }.filter { seen.insert($0).inserted }
            self.visibleSqueezeTools = parsed.isEmpty ? SqueezeTool.allCases : parsed
        } else {
            self.visibleSqueezeTools = SqueezeTool.allCases
        }
        if let rawPen = defaults.stringArray(forKey: Keys.visiblePenTools) {
            var seen = Set<PenFamily>()
            let parsed = rawPen.compactMap { PenFamily(rawValue: $0) }.filter { seen.insert($0).inserted }
            self.visiblePenTools = parsed.isEmpty ? PenFamily.allCases : parsed
        } else {
            self.visiblePenTools = PenFamily.allCases
        }
        self.pullToAddPageEnabled = defaults.object(forKey: Keys.pullToAddPage) == nil
            ? false : defaults.bool(forKey: Keys.pullToAddPage)
    }

    /// Automatically switches `stylusInputMode` to `.applePencil` as soon as Apple Pencil input is detected.
    func recordApplePencilInputIfNeeded() {
        guard stylusInputMode != .applePencil else { return }
        stylusInputMode = .applePencil
    }

    func disconnectApplePencil() {
        guard stylusInputMode != .otherStylus else { return }
        stylusInputMode = .otherStylus
    }

    func resetAllSettings() {
        if let bundleID = Bundle.main.bundleIdentifier {
            defaults.removePersistentDomain(forName: bundleID)
        }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("goodnotes.") {
            defaults.removeObject(forKey: key)
        }
        defaults.synchronize()

        lassoPencilProRotationEnabled = true
        lassoAnimatedOutlineEnabled = false
        stylusSensitivity = .medium
        pencilHoverToolPreviewEnabled = true
        pencilDoubleTapAction = .switchEraserAndLastTool
        pencilProSqueezeAction = .showToolPalette
        pencilProSqueezeHoldAction = .none
        pencilProHapticsEnabled = true
        pencilProShadowEnabled = true
        stylusInputMode = .otherStylus
        selectedExportFormat = .pdf
        exportKeepTemplate = true
        exportImageAsZip = false
        visibleNormalTools = Bar2NormalTool.defaultOrder
        visibleAccessoryTools = Bar2AccessoryTool.defaultOrder
        visibleSqueezeTools = SqueezeTool.allCases
        visiblePenTools = PenFamily.allCases
        pullToAddPageEnabled = false

        NotificationCenter.default.post(name: Self.didResetAllSettingsNotification, object: self)
        NotificationCenter.default.post(name: Self.toolbarLayoutDidChangeNotification, object: self)
        NotificationCenter.default.post(name: Self.squeezeLayoutDidChangeNotification, object: self)
        NotificationCenter.default.post(name: Self.penToolsLayoutDidChangeNotification, object: self)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func persistToolbarLayout() {
        defaults.set(visibleNormalTools.map(\.rawValue), forKey: Keys.visibleNormalTools)
        defaults.set(visibleAccessoryTools.map(\.rawValue), forKey: Keys.visibleAccessoryTools)
        NotificationCenter.default.post(name: Self.toolbarLayoutDidChangeNotification, object: self)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func persistSqueezeLayout() {
        defaults.set(visibleSqueezeTools.map(\.rawValue), forKey: Keys.visibleSqueezeTools)
        NotificationCenter.default.post(name: Self.squeezeLayoutDidChangeNotification, object: self)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func persistPenToolsLayout() {
        defaults.set(visiblePenTools.map(\.rawValue), forKey: Keys.visiblePenTools)
        NotificationCenter.default.post(name: Self.penToolsLayoutDidChangeNotification, object: self)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func setPullToAddPageEnabled(_ enabled: Bool) {
        guard pullToAddPageEnabled != enabled else { return }
        pullToAddPageEnabled = enabled
        defaults.set(enabled, forKey: Keys.pullToAddPage)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func canRemoveNormalTool(_ tool: Bar2NormalTool) -> Bool {
        visibleNormalTools.count > 1 && visibleNormalTools.contains(tool)
    }

    func removeNormalTool(_ tool: Bar2NormalTool) {
        guard canRemoveNormalTool(tool) else { return }
        visibleNormalTools.removeAll { $0 == tool }
        persistToolbarLayout()
    }

    func addNormalTool(_ tool: Bar2NormalTool) {
        guard !visibleNormalTools.contains(tool) else { return }
        visibleNormalTools.append(tool)
        persistToolbarLayout()
    }

    func moveNormalTool(from sourceIndex: Int, to destinationIndex: Int) {
        guard visibleNormalTools.indices.contains(sourceIndex),
              visibleNormalTools.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let item = visibleNormalTools.remove(at: sourceIndex)
        visibleNormalTools.insert(item, at: destinationIndex)
        persistToolbarLayout()
    }

    func removeAccessoryTool(_ accessory: Bar2AccessoryTool) {
        guard visibleAccessoryTools.contains(accessory) else { return }
        visibleAccessoryTools.removeAll { $0 == accessory }
        persistToolbarLayout()
    }

    func addAccessoryTool(_ accessory: Bar2AccessoryTool) {
        guard !visibleAccessoryTools.contains(accessory) else { return }
        visibleAccessoryTools.append(accessory)
        persistToolbarLayout()
    }

    func moveAccessoryTool(from sourceIndex: Int, to destinationIndex: Int) {
        guard visibleAccessoryTools.indices.contains(sourceIndex),
              visibleAccessoryTools.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let item = visibleAccessoryTools.remove(at: sourceIndex)
        visibleAccessoryTools.insert(item, at: destinationIndex)
        persistToolbarLayout()
    }

    func resetToolbarToDefault() {
        visibleNormalTools = Bar2NormalTool.defaultOrder
        visibleAccessoryTools = Bar2AccessoryTool.defaultOrder
        persistToolbarLayout()
    }

    func canRemoveSqueezeTool(_ tool: SqueezeTool) -> Bool {
        // V181 (#4): mindestens vier Werkzeuge bleiben in der Werkzeugpalette.
        visibleSqueezeTools.count > 4 && visibleSqueezeTools.contains(tool)
    }

    func removeSqueezeTool(_ tool: SqueezeTool) {
        guard canRemoveSqueezeTool(tool) else { return }
        visibleSqueezeTools.removeAll { $0 == tool }
        persistSqueezeLayout()
    }

    func addSqueezeTool(_ tool: SqueezeTool) {
        guard !visibleSqueezeTools.contains(tool) else { return }
        visibleSqueezeTools.append(tool)
        persistSqueezeLayout()
    }

    func moveSqueezeTool(from sourceIndex: Int, to destinationIndex: Int) {
        guard visibleSqueezeTools.indices.contains(sourceIndex),
              visibleSqueezeTools.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let item = visibleSqueezeTools.remove(at: sourceIndex)
        visibleSqueezeTools.insert(item, at: destinationIndex)
        persistSqueezeLayout()
    }

    func resetSqueezeToolsToDefault() {
        visibleSqueezeTools = SqueezeTool.allCases
        persistSqueezeLayout()
    }

    func canRemovePenTool(_ tool: PenFamily) -> Bool {
        visiblePenTools.count > 1 && visiblePenTools.contains(tool)
    }

    func removePenTool(_ tool: PenFamily) {
        guard canRemovePenTool(tool) else { return }
        visiblePenTools.removeAll { $0 == tool }
        persistPenToolsLayout()
    }

    func addPenTool(_ tool: PenFamily) {
        guard !visiblePenTools.contains(tool) else { return }
        visiblePenTools.append(tool)
        persistPenToolsLayout()
    }

    func movePenTool(from sourceIndex: Int, to destinationIndex: Int) {
        guard visiblePenTools.indices.contains(sourceIndex),
              visiblePenTools.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let item = visiblePenTools.remove(at: sourceIndex)
        visiblePenTools.insert(item, at: destinationIndex)
        persistPenToolsLayout()
    }

    func resetPenToolsToDefault() {
        visiblePenTools = PenFamily.allCases
        persistPenToolsLayout()
    }
}
