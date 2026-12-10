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

/// V200 (#34): „Auftauchen" — how long the Apple Pencil must hover still before the stroke
/// preview appears. The parenthetical durations are hints shown in the settings UI.
enum HoverPreviewAppearance: String, CaseIterable {
    case immediate = "immediate"
    case delayed = "delayed"
    case slow = "slow"
    case slowest = "slowest"
    case onSecondHover = "onSecondHover"

    var title: String {
        switch self {
        case .immediate: return "Sofort"
        case .delayed: return "Verzögert"
        case .slow: return "Langsam"
        case .slowest: return "Am Langsamsten"
        case .onSecondHover: return "Erst nach erneutem Hover"
        }
    }

    var hint: String {
        switch self {
        case .immediate: return ""
        case .delayed: return "0,25 s"
        case .slow: return "0,5 s"
        case .slowest: return "1 s"
        case .onSecondHover: return "erneut hovern"
        }
    }

    /// Delay (seconds) the pencil has to stay still before the preview fades in.
    /// `.onSecondHover` is handled separately (it needs a hover cancel in between).
    var delay: TimeInterval {
        switch self {
        case .immediate: return 0
        case .delayed: return 0.25
        case .slow: return 0.5
        case .slowest: return 1.0
        case .onSecondHover: return 0
        }
    }
}

/// V200 (#34): Tools that can own a hover stroke preview. Used by the
/// „Nur mit bestimmten Werkzeugen" exclusion list.
enum HoverPreviewTool: String, CaseIterable {
    case pen, highlighter, crayon, tape, drawShape, forms, laser

    var title: String {
        switch self {
        case .pen: return "Stift"
        case .highlighter: return "Textmarker"
        case .crayon: return "Buntstift"
        case .tape: return "Tape"
        case .drawShape: return "Draw Shape"
        case .forms: return "Formen"
        case .laser: return "Laser Pointer"
        }
    }

    var assetName: String {
        switch self {
        case .pen: return "BWPenBlack"
        case .highlighter: return "BWHighlighterBlack"
        case .crayon: return "BWPencilBlack"
        case .tape: return "BWTapeBlack"
        case .drawShape: return "BWDrawShapeBlack"
        case .forms: return "BWFormsToolBlack"
        case .laser: return "BWLaserBlack"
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

/// V197 (#1): Movement evidence gathered before the first ink is committed.
///
/// A capacitive pen and a finger are physically indistinguishable to UIKit, so the decision has
/// to be made from MOTION. Handwriting is slow, short and changes direction constantly;
/// panning/pinching is fast, long and (initially) straight. These thresholds are deliberately
/// conservative — a borderline gesture is treated as navigation, because a lost stroke is
/// recoverable while a stuck viewport is not.
/// V197 (#1): Contact radius above which a `.direct` touch is definitely a finger.
/// Fine capacitive pen tips report ~5–22 pt; a normal fingertip is reliably wider.
let fingerDefiniteRadiusPt: CGFloat = 26.0

enum MovementIntent {
    /// Slow / short / direction-changing → writing.
    case undecided
    /// Fast and/or far without reversing → pan or scroll.
    case navigation

    /// - Parameters:
    ///   - travelPt: distance travelled since touch-down, in points.
    ///   - elapsed: seconds since touch-down.
    ///   - directionChanges: how often the movement reversed noticeably.
    var impliesNavigation: Bool {
        self == .navigation
    }

    static func evaluate(travelPt: CGFloat,
                         elapsed: TimeInterval,
                         directionChanges: Int) -> MovementIntent {
        guard elapsed > 0.02 else { return .undecided }
        let speed = travelPt / CGFloat(max(0.02, elapsed))
        // V216 (#3): Writing wins ties — without Apple Pencil the first samples of a FAST
        // handwritten stroke used to trip the old gates (speed > 900 / travel > 26, or ANY
        // straight travel > 110) and the nascent stroke was thrown away: nach dem Loslassen
        // verschwindet die Linie, schreiben schlechter. Navigation now needs clearly
        // pan-like motion: a very fast flick (fast handwriting rarely sustains >1100 pt/s
        // straight), or a long, sustained, perfectly straight drag well beyond a stroke.
        if directionChanges <= 1, speed > 1100, travelPt > 40 { return .navigation }
        if directionChanges == 0, speed > 450, travelPt > 260 { return .navigation }
        return .undecided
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
                         isOnPaper: Bool = true,
                         intent: MovementIntent? = nil) -> DirectTouchRole {
        if touch.type == .pencil { return .stylus }
        guard AppSettingsStore.shared.stylusInputMode == .otherStylus else {
            return .finger
        }
        let palmR = minPalmRadius
        let radius = touch.majorRadius
        let effectiveLowerBound = max(0, radius - touch.majorRadiusTolerance)
        // V197 (#1): Using `effectiveLowerBound >= palmR - 4` rejected ordinary fingertips whose
        // tolerance pushed them close to the palm threshold, which made writing feel unresponsive.
        // Only a genuinely wide contact is a palm.
        let isClearlyPalm = radius >= palmR || effectiveLowerBound >= palmR + 2.0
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
        //
        // V197 (#1) REFINEMENT — this was the "zooming is still hard" complaint. A plain finger
        // tap on the paper started a STROKE, so the first finger of an intended two-finger pinch
        // had already begun drawing (and the pinch then looked broken). Three objective signals
        // now decide BEFORE any ink is touched, and all three default to navigation:
        //   • a rather large contact radius is a finger, not a fine pen tip;
        //   • a fast, long travel is a scroll/pinch swipe, not handwriting;
        //   • a second finger landing is ALWAYS navigation (handled at the call sites).
        if radius >= fingerDefiniteRadiusPt { return .finger }
        if let intent, intent.impliesNavigation { return .finger }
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
        static let stylusInputMode = "goodnotes.settings.stylusInputMode"
        static let stylusSensitivity = "goodnotes.settings.stylusSensitivity"
        static let pencilHoverToolPreviewEnabled = "goodnotes.settings.pencilHoverToolPreviewEnabled"
        static let pencilDoubleTapAction = "goodnotes.settings.pencilDoubleTapAction"
        static let pencilProSqueezeAction = "goodnotes.settings.pencilProSqueezeAction"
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
        // V200 (#34): extended stroke-preview settings.
        static let hoverPreviewAppearance = "goodnotes.settings.hoverPreviewAppearance"
        static let hoverPreviewVisibility = "goodnotes.settings.hoverPreviewVisibility"
        static let hoverPreviewToolFilterEnabled = "goodnotes.settings.hoverPreviewToolFilterEnabled"
        static let hoverPreviewDisabledTools = "goodnotes.settings.hoverPreviewDisabledTools"
    }

    private let defaults: UserDefaults

    var lassoPencilProRotationEnabled: Bool {
        didSet {
            guard oldValue != lassoPencilProRotationEnabled else { return }
            defaults.set(lassoPencilProRotationEnabled, forKey: Keys.lassoPencilProRotation)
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

    /// V200 (#34): „Auftauchen" — delay before the hover stroke preview appears.
    var hoverPreviewAppearance: HoverPreviewAppearance {
        didSet {
            guard oldValue != hoverPreviewAppearance else { return }
            defaults.set(hoverPreviewAppearance.rawValue, forKey: Keys.hoverPreviewAppearance)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// V200 (#34): „Sichtbarkeit" — opacity step of the hover dot in percent (25/50/75/100).
    var hoverPreviewVisibilityPercent: Int {
        didSet {
            let clamped = min(100, max(25, hoverPreviewVisibilityPercent))
            if clamped != hoverPreviewVisibilityPercent {
                hoverPreviewVisibilityPercent = clamped
                return
            }
            guard oldValue != hoverPreviewVisibilityPercent else { return }
            defaults.set(hoverPreviewVisibilityPercent, forKey: Keys.hoverPreviewVisibility)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    var hoverPreviewVisibility: CGFloat { CGFloat(hoverPreviewVisibilityPercent) / 100.0 }

    /// V200 (#34): „Nur mit bestimmten Werkzeugen" — when on, the tools in
    /// `hoverPreviewDisabledTools` get no stroke preview at all.
    var hoverPreviewToolFilterEnabled: Bool {
        didSet {
            guard oldValue != hoverPreviewToolFilterEnabled else { return }
            defaults.set(hoverPreviewToolFilterEnabled, forKey: Keys.hoverPreviewToolFilterEnabled)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Tools that should NOT show a stroke preview (only honoured while the filter is on).
    var hoverPreviewDisabledTools: Set<HoverPreviewTool> {
        didSet {
            guard oldValue != hoverPreviewDisabledTools else { return }
            defaults.set(hoverPreviewDisabledTools.map(\.rawValue).sorted(),
                         forKey: Keys.hoverPreviewDisabledTools)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Returns whether the hover preview is allowed for `tool` (ignores the master toggle).
    func hoverPreviewAllowed(for tool: HoverPreviewTool?) -> Bool {
        guard let tool else { return true }
        guard hoverPreviewToolFilterEnabled else { return true }
        // Nothing ticked = no restriction (the sub-menu collapses back to the master row).
        guard !hoverPreviewDisabledTools.isEmpty else { return true }
        return !hoverPreviewDisabledTools.contains(tool)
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
        if let rawSens = defaults.string(forKey: Keys.stylusSensitivity),
           let sens = StylusSensitivity(rawValue: rawSens) {
            self.stylusSensitivity = sens
        } else {
            self.stylusSensitivity = .medium
        }
        self.pencilHoverToolPreviewEnabled = defaults.object(forKey: Keys.pencilHoverToolPreviewEnabled) == nil
            ? true : defaults.bool(forKey: Keys.pencilHoverToolPreviewEnabled)
        if let raw = defaults.string(forKey: Keys.hoverPreviewAppearance),
           let appearance = HoverPreviewAppearance(rawValue: raw) {
            self.hoverPreviewAppearance = appearance
        } else {
            self.hoverPreviewAppearance = .immediate
        }
        if defaults.object(forKey: Keys.hoverPreviewVisibility) == nil {
            self.hoverPreviewVisibilityPercent = 100
        } else {
            self.hoverPreviewVisibilityPercent = min(100, max(25, defaults.integer(forKey: Keys.hoverPreviewVisibility)))
        }
        self.hoverPreviewToolFilterEnabled =
            defaults.object(forKey: Keys.hoverPreviewToolFilterEnabled) == nil
            ? false : defaults.bool(forKey: Keys.hoverPreviewToolFilterEnabled)
        let disabledRaw = defaults.stringArray(forKey: Keys.hoverPreviewDisabledTools) ?? []
        self.hoverPreviewDisabledTools = Set(disabledRaw.compactMap(HoverPreviewTool.init(rawValue:)))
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
        stylusSensitivity = .medium
        pencilHoverToolPreviewEnabled = true
        hoverPreviewAppearance = .immediate
        hoverPreviewVisibilityPercent = 100
        hoverPreviewToolFilterEnabled = false
        hoverPreviewDisabledTools = []
        pencilDoubleTapAction = .switchEraserAndLastTool
        pencilProSqueezeAction = .showToolPalette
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
