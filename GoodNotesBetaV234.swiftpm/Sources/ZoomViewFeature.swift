import UIKit

// MARK: - V104 (#16): Zoom View Mode ("Zoom Ansicht Modus")
// Complete bottom zoom writing deck + upper overview green target box & vertical margin guide.

/// Document-space state for Zoom View Mode (document-width normalized coordinates:
/// x spans `[docMinX, docMaxX]` across mixed page widths, y spans `[0, docHeightNorm]`).
/// V155 (P2): which return line a clamp/drag refers to. File scope so both
/// `ZoomViewState.clampMarginLine(moving:)` and the NotebookView drag
/// handlers can name it without qualification.
enum MarginLine { case left, right }

struct ZoomViewState {
    static let lineHeightDefaultsKey = "goodnotes.zoomReturnLineHeightCM"
    static let autoAdvanceDefaultsKey = "goodnotes.zoomAutoAdvanceEnabled"

    var zoomRectDoc: CGRect = CGRect(x: 0.1, y: 0.1, width: 0.42, height: 0.18)
    /// Normalized X position of the vertical green return-margin line across all pages.
    var marginXDoc: CGFloat = 0.0
    /// V116 (#7): Second return line on the RIGHT of the paper. Everything drawn to its
    /// left is untouched; behind it (to the right) the Zoom View behaves as if the sheet
    /// ended there, so the box stops there instead of running into empty space.
    var rightMarginXDoc: CGFloat = 1.0
    /// V116 (#7): Offset of the left return line from its page's left edge (0…1 of page width).
    /// Lets the line follow exactly as far from the left when switching to a narrower page.
    var marginPageOffset: CGFloat = 0.0
    /// Same for the right line, measured from the page's right edge.
    var rightMarginPageOffset: CGFloat = 0.0

    /// V116 (#7): "Automatische Zeilenhöhe" — session only (deliberately NOT persisted).
    /// When disabled the Enter line height becomes user-editable.
    var autoLineHeightEnabled = true
    /// Whether the left-35% blue auto-advance preview zone is currently active.
    var autoAdvancePreviewActive: Bool = false
    /// Target document X & Y positions that the Zoom Area jumps to when writing in the blue box.
    var autoAdvanceTargetXDoc: CGFloat = 0.0
    var autoAdvanceTargetYDoc: CGFloat = 0.0
    /// True when the blue box is previewing the next line (at the right page edge, matching Enter).
    var autoAdvanceIsNextLine: Bool = false
    var autoAdvancePreviewFraction: CGFloat = 0.35

    /// V106 (#6): Persisted Enter/next-line vertical jump distance in centimeters (`0.1 cm`…`5.0 cm`).
    var returnLineHeightCM: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: ZoomViewState.lineHeightDefaultsKey)
        if saved >= 0.1 && saved <= 5.0 { return CGFloat(saved) }
        return 0.5
    }() {
        didSet {
            let clamped = max(0.1, min(5.0, (returnLineHeightCM * 10).rounded() / 10))
            if clamped != returnLineHeightCM { returnLineHeightCM = clamped }
            UserDefaults.standard.set(Double(clamped), forKey: Self.lineHeightDefaultsKey)
        }
    }

    /// V106 (#6): Persisted toggle for Automatic Advance ("Automatischer Vorschub", default ON).
    var autoAdvanceEnabled: Bool = {
        if UserDefaults.standard.object(forKey: ZoomViewState.autoAdvanceDefaultsKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: ZoomViewState.autoAdvanceDefaultsKey)
    }() {
        didSet {
            UserDefaults.standard.set(autoAdvanceEnabled, forKey: Self.autoAdvanceDefaultsKey)
            if !autoAdvanceEnabled {
                autoAdvancePreviewActive = false
                autoAdvanceIsNextLine = false
            }
        }
    }

    /// V220 (#4): gemeinsam mit `effectiveMaximumZoom` (0.14 = ≙7×) — „8× zu stark,
    /// aber nicht wieder zu klein".
    /// V233 (#3) hatte den Floor auf 0.08 gelockert (Zwei-Zeilen-Box). V234 (#4):
    /// Die Limits im Zoom-Bereich müssen EXAKT den Limits des normalen
    /// Sichtbereichs entsprechen — `NotebookView.zoomAreaWidthLimits()` leitet
    /// min/max jetzt live aus `effectiveMaximumZoom`/`effectiveMinimumZoom` ab
    /// und übergibt sie an die Gesture-/Settle-Pfade. Diese Konstante bleibt als
    /// Fallback/Default (0.14 ≙ Haupt-Canvas-Konstante, für A5 exakt).
    static let minBoxWidthNorm: CGFloat = 0.14
    static let maxBoxWidthNorm: CGFloat = 0.92
    /// V105 (#10g) allowed 50%; V151 (#2) raised it so the green box can reach
    /// further past the page edge and the user can write beyond the paper edge.
    static let edgeOverhangFraction: CGFloat = 0.75
    /// V155 (P2): The ONLY limit for how close the two return lines may sit
    /// together — a small CONSTANT in document-width units (~2.2 mm on A5).
    /// V154's 0.004 (~0.6 mm) was too tight: the 26 pt grips then overlapped
    /// their own 28 pt hit zones, so a touch between the lines grabbed the
    /// WRONG grip and "one line dragged the other". The limit stays small and
    /// is now enforced identically in BOTH directions (see `clampMarginLine`:
    /// the DRAGGED line stops at the constant distance; the other never moves).
    static let minMarginLineSpacingNorm: CGFloat = 0.015

    func returnLineStepNorm(docWidthMM: CGFloat = 148.0) -> CGFloat {
        (returnLineHeightCM * 10.0) / max(10.0, docWidthMM)
    }

    /// V116 (#7): With automatic line height ON the Enter jump keeps the current spacing
    /// (template-owned, uneditable); OFF uses the user's slider value.
    func effectiveReturnLineStepNorm(docWidthMM: CGFloat = 148.0,
                                     automaticStep: CGFloat?) -> CGFloat {
        if autoLineHeightEnabled, let automaticStep, automaticStep > 0.0001 {
            return automaticStep
        }
        return returnLineStepNorm(docWidthMM: docWidthMM)
    }

    mutating func clamp(aspect: CGFloat, docHeightNorm: CGFloat,
                        docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0,
                        maxWidthNorm: CGFloat? = nil,
                        minWidthNorm: CGFloat = ZoomViewState.minBoxWidthNorm) {
        let safeAspect = max(0.25, aspect)
        let docSpanX = max(0.2, docMaxX - docMinX)
        // V234 (#4): Floor aus dem abgeleiteten Limit des Hosts (Default = Konstante).
        let minW = max(0.001, minWidthNorm)
        let maxWByHeight = max(minW, docHeightNorm * safeAspect)
        let pageCap = maxWidthNorm.map { max(minW, $0) } ?? .greatestFiniteMagnitude
        let maxW = min(Self.maxBoxWidthNorm * docSpanX, docSpanX, maxWByHeight, pageCap)
        let w = max(minW, min(maxW, zoomRectDoc.width))
        let h = min(docHeightNorm * 1.5, w / safeAspect)
        let finalW = min(docSpanX, h * safeAspect)
        let overX = finalW * Self.edgeOverhangFraction
        let overY = h * Self.edgeOverhangFraction
        let minX = docMinX - overX
        let maxX = docMaxX - finalW + overX
        let minY = -overY
        let maxY = docHeightNorm - h + overY
        let x = max(minX, min(maxX, zoomRectDoc.origin.x))
        let y = max(minY, min(maxY, zoomRectDoc.origin.y))
        zoomRectDoc = CGRect(x: x, y: y, width: finalW, height: h)
        clampMarginLine(docMinX: docMinX, docMaxX: docMaxX)
    }

    /// V158 (P2d): Position-only clamp for the freshly derived two-line box.
    /// The generic `clamp` enforces `minBoxWidthNorm` as a hard floor, which
    /// INFLATES the two-line box on wide documents (A4/A3 landscape, wide
    /// custom templates) and fine grids (millimeter) — the user then saw four
    /// lines instead of two. Here the exact two-line geometry (width, height,
    /// aspect) is preserved; only the origin is clamped into the same
    /// reachable band the generic clamp uses, and the margin-line spacing
    /// invariant is repaired as usual.
    mutating func clampTwoLineBoxPosition(aspect: CGFloat, docHeightNorm: CGFloat,
                                          docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0,
                                          maxWidthNorm: CGFloat? = nil) {
        let safeAspect = max(0.25, aspect)
        let docSpanX = max(0.2, docMaxX - docMinX)
        let pageCap = maxWidthNorm ?? .greatestFiniteMagnitude
        let w = min(zoomRectDoc.width, docSpanX, pageCap)
        let h = w / safeAspect
        let overX = w * Self.edgeOverhangFraction
        let overY = h * Self.edgeOverhangFraction
        let minX = docMinX - overX
        let maxX = docMaxX - w + overX
        let minY = -overY
        let maxY = docHeightNorm - h + overY
        let x = max(minX, min(maxX, zoomRectDoc.origin.x))
        let y = max(minY, min(maxY, zoomRectDoc.origin.y))
        zoomRectDoc = CGRect(x: x, y: y, width: w, height: h)
        clampMarginLine(docMinX: docMinX, docMaxX: docMaxX)
    }

    /// V155 (P2): `moving` names the line the user is dragging. The spacing
    /// limit `minMarginLineSpacingNorm` is enforced by stopping THAT line at
    /// the same constant distance from the other — the stationary line NEVER
    /// moves (V154 pushed the right line whenever the left was dragged, which
    /// read as "one line drags the other"). Without `moving` (programmatic
    /// calls: box clamps, template changes) the invariant is repaired the old
    /// way, right line yields.
    mutating func clampMarginLine(docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0,
                                  moving: MarginLine? = nil) {
        let gap = Self.minMarginLineSpacingNorm
        let safeMaxLeft = max(docMinX, docMaxX - gap)
        marginXDoc = max(docMinX, min(safeMaxLeft, marginXDoc))
        switch moving {
        case .left:
            // Stop at the constant distance LEFT of the right line.
            marginXDoc = min(marginXDoc, rightMarginXDoc - gap)
            marginXDoc = max(docMinX, marginXDoc)
        case .right:
            // Stop at the constant distance RIGHT of the left line.
            rightMarginXDoc = max(rightMarginXDoc, marginXDoc + gap)
            rightMarginXDoc = min(docMaxX, rightMarginXDoc)
        case .none:
            let minRight = min(docMaxX, marginXDoc + gap)
            rightMarginXDoc = min(docMaxX, max(minRight, rightMarginXDoc))
        }
    }

    /// V116 (#7): Effective right paper edge — the right return line when it sits inside
    /// the sheet, otherwise the real sheet end.
    /// V116 (#7): Keeps each return line at the SAME distance from its page edge
    /// (left line from left edge, right line from right edge) whenever the Zoom View
    /// moves onto a page of different width — clamped to the page, never drifting.
    mutating func applyReturnLineOffsets(toPage page: CGRect) {
        guard page.width > 0.001 else { return }
        let leftTarget = page.minX + marginPageOffset * page.width
        let rightTarget = page.maxX - rightMarginPageOffset * page.width
        marginXDoc = max(page.minX, min(page.maxX, leftTarget))
        rightMarginXDoc = max(page.minX, min(page.maxX, rightTarget))
        if rightMarginXDoc - marginXDoc < Self.minMarginLineSpacingNorm {
            // V155 (P2): repair the spacing ONE-SIDED — the right line yields
            // at the same constant distance. V154 pushed BOTH lines apart from
            // their midpoint, which read as "dragging one line drags the
            // other" whenever the two ended up too close after a page switch.
            rightMarginXDoc = min(page.maxX, marginXDoc + Self.minMarginLineSpacingNorm)
        }
    }

    func effectiveDocMaxX(docMaxX: CGFloat) -> CGFloat {
        min(docMaxX, rightMarginXDoc)
    }

    func canShiftLeft(docMinX: CGFloat = 0.0) -> Bool {
        zoomRectDoc.minX > docMinX - (zoomRectDoc.width * Self.edgeOverhangFraction) + 0.002
    }
    func canShiftRight(docMaxX: CGFloat = 1.0) -> Bool {
        zoomRectDoc.maxX < docMaxX + (zoomRectDoc.width * Self.edgeOverhangFraction) - 0.002
    }

    /// V116 (#7): Elastic resistance while dragging the box past its limits — the box keeps
    /// following the finger, but with the same diminishing give as the normal canvas, so
    /// release always springs back from where the finger left it.
    func rubberBanded(_ rect: CGRect, docMinX: CGFloat, docMaxX: CGFloat,
                      docHeightNorm: CGFloat) -> CGRect {
        let overX = rect.width * Self.edgeOverhangFraction
        let overY = rect.height * Self.edgeOverhangFraction
        let minX = docMinX - overX
        let maxX = docMaxX - rect.width + overX
        let minY = -overY
        let maxY = docHeightNorm - rect.height + overY
        // Same dimension-relative resistance as the main page's pan.
        let giveX = max(0.000001, rect.width * 0.55)
        let giveY = max(0.000001, rect.height * 0.55)
        func resist(_ value: CGFloat, lower: CGFloat, upper: CGFloat, give: CGFloat) -> CGFloat {
            if value < lower {
                let excess = lower - value
                return lower - give * 0.38 * excess / (give + 0.38 * excess)
            }
            if value > upper {
                let excess = value - upper
                return upper + give * 0.38 * excess / (give + 0.38 * excess)
            }
            return value
        }
        return CGRect(
            x: resist(rect.origin.x, lower: min(minX, maxX), upper: max(minX, maxX), give: giveX),
            y: resist(rect.origin.y, lower: min(minY, maxY), upper: max(minY, maxY), give: giveY),
            width: rect.width, height: rect.height)
    }

    mutating func shiftHorizontal(fraction: CGFloat, docHeightNorm: CGFloat, aspect: CGFloat,
                                  docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0) {
        zoomRectDoc.origin.x += zoomRectDoc.width * fraction
        autoAdvancePreviewActive = false
        autoAdvanceIsNextLine = false
        clamp(aspect: aspect, docHeightNorm: docHeightNorm, docMinX: docMinX, docMaxX: docMaxX)
    }

    mutating func advanceNewLine(docHeightNorm: CGFloat, aspect: CGFloat,
                                 docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0,
                                 docWidthMM: CGFloat = 148.0,
                                 automaticStep: CGFloat? = nil) {
        zoomRectDoc.origin.x = marginXDoc
        zoomRectDoc.origin.y += effectiveReturnLineStepNorm(docWidthMM: docWidthMM,
                                                           automaticStep: automaticStep)
        autoAdvancePreviewActive = false
        autoAdvanceIsNextLine = false
        clamp(aspect: aspect, docHeightNorm: docHeightNorm, docMinX: docMinX, docMaxX: docMaxX)
    }

    /// Computes the preview doc rect shown in the left auto-advance zone (continuing
    /// right next to the user's last written ink at ~15% from the left edge after
    /// the advance — V151 #2 — or previewing the start of the next line when the
    /// user reached the right page edge).
    func autoAdvancePreviewDocRect() -> CGRect {
        let previewW = zoomRectDoc.width * autoAdvancePreviewFraction
        return CGRect(x: autoAdvanceTargetXDoc,
                      y: autoAdvanceTargetYDoc,
                      width: previewW,
                      height: zoomRectDoc.height)
    }

    /// V106 (#6), V151 (#2): Called ONLY after a stroke finishes (never live mid-stroke!).
    /// - Frames the trailing written ink at ~15% from the left edge of the green box (85% free space!).
    /// - When at the right edge of the active page, switches to a next-line preview (matching Enter).
    @discardableResult
    mutating func updateAutoAdvanceAfterStroke(lastWrittenMaxXDoc: CGFloat,
                                               activePageMinX: CGFloat,
                                               activePageMaxX: CGFloat,
                                               docHeightNorm: CGFloat,
                                               docMinX: CGFloat = 0.0,
                                               docMaxX: CGFloat = 1.0,
                                               docWidthMM: CGFloat = 148.0,
                                               automaticStep: CGFloat? = nil) -> Bool {
        guard autoAdvanceEnabled else {
            autoAdvancePreviewActive = false
            autoAdvanceIsNextLine = false
            return false
        }
        let visibleFraction = min(1, max(0, (activePageMaxX - zoomRectDoc.minX) / max(0.00001, zoomRectDoc.width)))
        autoAdvancePreviewFraction = 0.35 * visibleFraction
        let previewW = zoomRectDoc.width * autoAdvancePreviewFraction
        let edgeInsideBox = zoomRectDoc.maxX >= activePageMaxX
        let written = max(0, lastWrittenMaxXDoc - zoomRectDoc.minX)
        let writable = max(0, activePageMaxX - zoomRectDoc.minX)
        // If the right return line is visible, the next line becomes available
        // halfway across the remaining writable strip, not halfway across blank space.
        if edgeInsideBox && writable > 0 && written >= writable * 0.5 {
            let nextY = zoomRectDoc.minY +
                effectiveReturnLineStepNorm(docWidthMM: docWidthMM, automaticStep: automaticStep)
            let maxY = docHeightNorm - zoomRectDoc.height + zoomRectDoc.height * Self.edgeOverhangFraction
            autoAdvanceTargetXDoc = max(activePageMinX - zoomRectDoc.width * 0.035,
                min(activePageMaxX - zoomRectDoc.width * 0.5, marginXDoc - zoomRectDoc.width * 0.035))
            autoAdvanceTargetYDoc = min(maxY, nextY)
            autoAdvanceIsNextLine = true
            autoAdvancePreviewActive = true
            return true
        }
        guard !edgeInsideBox, canShiftRight(docMaxX: activePageMaxX) else {
            autoAdvancePreviewActive = false
            autoAdvanceIsNextLine = false
            return false
        }

        // V151 (#2): written ink stays at ~15% from the left edge of the green
        // box after the advance, so the continuation area on the right is wide
        // and the ink is never squeezed into the box edge.
        let desiredTarget = lastWrittenMaxXDoc - previewW * 0.15
        let minTarget = zoomRectDoc.minX + zoomRectDoc.width * 0.08
        let maxTarget = activePageMaxX - zoomRectDoc.width + zoomRectDoc.width * Self.edgeOverhangFraction
        let clampedTarget = min(maxTarget, max(minTarget, desiredTarget))
        guard clampedTarget > zoomRectDoc.minX + 0.004 else {
            return autoAdvancePreviewActive
        }
        autoAdvanceTargetXDoc = clampedTarget
        autoAdvanceTargetYDoc = zoomRectDoc.minY
        autoAdvanceIsNextLine = false
        autoAdvancePreviewActive = true
        return true
    }

    mutating func commitAutoAdvanceJump(aspect: CGFloat, docHeightNorm: CGFloat,
                                        docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0) {
        guard autoAdvancePreviewActive else { return }
        zoomRectDoc.origin = CGPoint(x: autoAdvanceTargetXDoc, y: autoAdvanceTargetYDoc)
        autoAdvancePreviewActive = false
        autoAdvanceIsNextLine = false
        clamp(aspect: aspect, docHeightNorm: docHeightNorm, docMinX: docMinX, docMaxX: docMaxX)
    }
}

// MARK: - Upper Overview Overlay (Green Box + Full-Document Green Vertical Margin Line)

final class ZoomOverviewOverlayView: UIView, UIGestureRecognizerDelegate {
    var onDragZoomBoxDelta: ((CGPoint) -> Void)?      // delta in overview view points
    var onZoomBoxEnd: (() -> Void)?
    var onZoomBoxBegin: (() -> Void)?
    var onPinchZoomBoxScale: ((CGFloat) -> Void)?     // relative scale factor
    var onDragMarginLineX: ((CGFloat) -> Void)?       // new screen X in self coordinates
    /// V116 (#7): Drag the RIGHT return line (inverse purpose: sheet ends there).
    var onDragRightMarginLineX: ((CGFloat) -> Void)?

    private(set) var greenBoxScreenFrame: CGRect = .zero
    private(set) var marginLineScreenX: CGFloat = 0
    private(set) var rightMarginLineScreenX: CGFloat = 0
    private(set) var marginLineMinY: CGFloat = 0
    private(set) var marginLineMaxY: CGFloat = 0
    private(set) var marginHandleCenter: CGPoint = .zero
    private(set) var overviewClipRect: CGRect = .zero

    private let boxLayer = CAShapeLayer()
    private let marginLineLayer = CAShapeLayer()
    private let rightMarginLineLayer = CAShapeLayer()
    /// V152 (P2 #1): The two return lines ALSO marked INSIDE the green Zoom Box, so it
    /// is instantly clear where a new line must start (left line) and where the sheet
    /// ends (right line) — e.g. for the line break / Enter jump.
    private let boxMarginLineLayer = CAShapeLayer()
    private let boxRightMarginLineLayer = CAShapeLayer()
    private let marginHandleView = UIView()
    private let marginHandleIconView = UIImageView()
    private let rightMarginHandleView = UIView()
    private let rightMarginHandleIconView = UIImageView()

    private lazy var boxPan = UIPanGestureRecognizer(target: self, action: #selector(handleBoxPan(_:)))
    private lazy var boxPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleBoxPinch(_:)))
    private lazy var marginPan = UIPanGestureRecognizer(target: self, action: #selector(handleMarginPan(_:)))
    private lazy var rightMarginPan = UIPanGestureRecognizer(target: self, action: #selector(handleRightMarginPan(_:)))

    func setNavigationEnabled(_ enabled: Bool) {
        boxPan.isEnabled = enabled
        boxPinch.isEnabled = enabled
        marginPan.isEnabled = enabled
        rightMarginPan.isEnabled = enabled
    }

    private var lastPanPoint: CGPoint = .zero
    private var lastPinchScale: CGFloat = 1.0
    private var activeDragMode: DragMode = .none
    private enum DragMode { case none, box, margin }

    private static let darkGreen = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = true

        boxLayer.strokeColor = Self.darkGreen.cgColor
        boxLayer.fillColor = Self.darkGreen.withAlphaComponent(0.16).cgColor
        boxLayer.lineWidth = 2.8
        boxLayer.lineJoin = .round
        layer.addSublayer(boxLayer)

        marginLineLayer.strokeColor = Self.darkGreen.withAlphaComponent(0.92).cgColor
        marginLineLayer.lineWidth = 2.5
        marginLineLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(marginLineLayer)

        // V116 (#7): Right-hand return line (mirrored purpose).
        rightMarginLineLayer.strokeColor = Self.darkGreen.withAlphaComponent(0.92).cgColor
        rightMarginLineLayer.lineWidth = 2.5
        rightMarginLineLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(rightMarginLineLayer)

        // V152 (P2 #1): Return-line marks inside the green box (slightly narrower &
        // brighter than the full-height overview lines so they read as box markings).
        // V158 (P2): the return lines must stay VISIBLE inside the green
        // preview box too — solid, not dashed ("grün gestrichelt … keine
        // Linie … auch nicht die linie im sichtbaren bereich"). Same solid
        // dark-green as the overview lines, drawn above the box fill.
        boxMarginLineLayer.strokeColor = Self.darkGreen.withAlphaComponent(0.95).cgColor
        boxMarginLineLayer.lineWidth = 2.0
        boxMarginLineLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(boxMarginLineLayer)
        boxRightMarginLineLayer.strokeColor = Self.darkGreen.withAlphaComponent(0.95).cgColor
        boxRightMarginLineLayer.lineWidth = 2.0
        boxRightMarginLineLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(boxRightMarginLineLayer)

        marginHandleView.backgroundColor = Self.darkGreen
        marginHandleView.layer.cornerRadius = 13
        marginHandleView.layer.borderWidth = 2.2
        marginHandleView.layer.borderColor = UIColor.white.cgColor
        marginHandleView.layer.shadowColor = UIColor.black.cgColor
        marginHandleView.layer.shadowOpacity = 0.28
        marginHandleView.layer.shadowRadius = 4
        marginHandleView.layer.shadowOffset = CGSize(width: 0, height: 1)
        marginHandleView.isUserInteractionEnabled = false
        addSubview(marginHandleView)

        marginHandleIconView.image = UIImage(named: "B03SideGrabberWhite", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        marginHandleIconView.contentMode = .scaleAspectFit
        marginHandleIconView.isUserInteractionEnabled = false
        marginHandleView.addSubview(marginHandleIconView)

        rightMarginHandleView.backgroundColor = Self.darkGreen
        rightMarginHandleView.layer.cornerRadius = 13
        rightMarginHandleView.layer.borderWidth = 2.2
        rightMarginHandleView.layer.borderColor = UIColor.white.cgColor
        rightMarginHandleView.layer.shadowColor = UIColor.black.cgColor
        rightMarginHandleView.layer.shadowOpacity = 0.28
        rightMarginHandleView.layer.shadowRadius = 4
        rightMarginHandleView.layer.shadowOffset = CGSize(width: 0, height: 1)
        rightMarginHandleView.isUserInteractionEnabled = false
        addSubview(rightMarginHandleView)
        rightMarginHandleIconView.image = UIImage(named: "B03SideGrabberWhite", in: .module, compatibleWith: nil)?.withRenderingMode(.alwaysOriginal)
        rightMarginHandleIconView.contentMode = .scaleAspectFit
        rightMarginHandleIconView.isUserInteractionEnabled = false
        rightMarginHandleView.addSubview(rightMarginHandleIconView)

        let bothTouchTypes: [NSNumber] = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]

        boxPan.maximumNumberOfTouches = 1
        boxPan.allowedTouchTypes = bothTouchTypes
        boxPan.delegate = self
        addGestureRecognizer(boxPan)

        boxPinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        boxPinch.delegate = self
        addGestureRecognizer(boxPinch)

        marginPan.maximumNumberOfTouches = 1
        marginPan.allowedTouchTypes = bothTouchTypes
        marginPan.delegate = self
        addGestureRecognizer(marginPan)

        rightMarginPan.maximumNumberOfTouches = 1
        rightMarginPan.allowedTouchTypes = bothTouchTypes
        rightMarginPan.delegate = self
        addGestureRecognizer(rightMarginPan)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func updateGeometry(greenBox: CGRect,
                        marginX: CGFloat,
                        docMinY: CGFloat,
                        docMaxY: CGFloat,
                        overviewViewport: CGRect,
                        rightMarginX: CGFloat? = nil,
                        pageSpansY: [(minY: CGFloat, maxY: CGFloat)] = []) {
        greenBoxScreenFrame = greenBox
        marginLineScreenX = marginX
        let resolvedRight = rightMarginX ?? overviewViewport.maxX
        rightMarginLineScreenX = resolvedRight
        // V155 (P2, two-page fix): `pageSpansY` carries the screen-Y span of
        // EVERY page the green box intersects. The union drives the grips and
        // the drag hit-range; the individual spans drive the line paths, so a
        // box across two pages shows the return lines on BOTH pages instead of
        // only the dominant one ("shows only one page" complaint). With a
        // single page this is exactly the old docMinY/docMaxY behaviour.
        let spansY: [(minY: CGFloat, maxY: CGFloat)] =
            pageSpansY.isEmpty ? [(minY: docMinY, maxY: docMaxY)] : pageSpansY
        let unionMinY = spansY.map { $0.minY }.min() ?? docMinY
        let unionMaxY = spansY.map { $0.maxY }.max() ?? docMaxY
        marginLineMinY = unionMinY
        marginLineMaxY = unionMaxY
        overviewClipRect = overviewViewport

        // V154 (P2): The grips sit at the MIDDLE of the return line's visible
        // segment and follow it exactly — line moves up, grips move up; line
        // moves down, grips move down (direct user spec, replacing V153's
        // "always at the maximum visible extent").
        // V155 (P2): when the line lies completely outside the viewport the
        // grips NO LONGER pin to the edge it hides behind — they follow the
        // line's true centre and scroll fully BEHIND the visible area (the
        // overlay mask clips them), exactly as the user asked.
        let lineTop = max(overviewViewport.minY + 18, unionMinY)
        let lineBottom = min(overviewViewport.maxY - 18, unionMaxY)
        let handleY: CGFloat
        if lineBottom > lineTop {
            handleY = (lineTop + lineBottom) * 0.5
        } else {
            handleY = (unionMinY + unionMaxY) * 0.5
        }
        marginHandleCenter = CGPoint(x: marginX, y: handleY)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let maskLayer = (layer.mask as? CAShapeLayer) ?? CAShapeLayer()
        maskLayer.path = UIBezierPath(rect: overviewViewport).cgPath
        layer.mask = maskLayer

        // V155 (P2): the SOLID return lines stop at the green box instead of
        // showing through its translucent fill — inside the box only the dashed
        // mark reflects the line ("im grünen Kasten wird eine Linie angezeigt,
        // die ich überhaupt nicht wollte"). Lines outside the box X-range are
        // unaffected and keep their full extent.
        // V155 (P2, two-page fix): segments are built PER intersecting page,
        // so both pages of a two-page document show their line.
        func lineSegments(at x: CGFloat) -> [(y0: CGFloat, y1: CGFloat)] {
            let crossesBoxX = x >= greenBox.minX + 1.5 && x <= greenBox.maxX - 1.5
            var segments: [(y0: CGFloat, y1: CGFloat)] = []
            for span in spansY {
                let top = max(overviewViewport.minY, span.minY)
                let bottom = min(overviewViewport.maxY, span.maxY)
                guard bottom > top else { continue }
                guard crossesBoxX, greenBox.height >= 10 else {
                    segments.append((top, bottom))
                    continue
                }
                // V158 (P2): the lines DO run through the box now — solid,
                // one continuous segment per page (no border cut, no dash).
                segments.append((top, bottom))
            }
            return segments
        }
        func lineLayerPath(at x: CGFloat) -> CGPath? {
            let segments = lineSegments(at: x)
            guard !segments.isEmpty else { return nil }
            let path = UIBezierPath()
            for segment in segments {
                path.move(to: CGPoint(x: x, y: segment.y0))
                path.addLine(to: CGPoint(x: x, y: segment.y1))
            }
            return path.cgPath
        }
        marginLineLayer.path = lineLayerPath(at: marginX)
        rightMarginLineLayer.path = lineLayerPath(at: resolvedRight)
        rightMarginHandleView.frame = CGRect(x: resolvedRight - 13,
                                             y: marginHandleCenter.y - 13,
                                             width: 26, height: 26)

        rightMarginHandleIconView.frame = rightMarginHandleView.bounds.insetBy(dx: 4, dy: 4)
        boxLayer.path = UIBezierPath(roundedRect: greenBox, cornerRadius: 4).cgPath
        marginHandleView.frame = CGRect(x: marginHandleCenter.x - 13,
                                        y: marginHandleCenter.y - 13,
                                        width: 26, height: 26)
        marginHandleIconView.frame = marginHandleView.bounds.insetBy(dx: 4, dy: 4)

        // V158 (P2): the user REQUIRES the return lines inside the green
        // preview box as SOLID lines ("grün … in der box … als linien … die
        // linien müssen auch im sichtbaren bereich sein"). The box fill is
        // translucent, so the solid overview lines (which now run through the
        // box) already show inside it; these two box-mark layers stay empty so
        // no second, offset line appears next to them. The auto-advance strip
        // keeps its own solid marks via `updateAutoAdvanceReturnLines`.
        boxMarginLineLayer.path = nil
        boxRightMarginLineLayer.path = nil
        CATransaction.commit()
    }

    private func hitsMarginHandle(_ point: CGPoint) -> Bool {
        hypot(point.x - marginHandleCenter.x, point.y - marginHandleCenter.y) <= 28
    }

    private func hitsRightMarginHandle(_ point: CGPoint) -> Bool {
        let center = CGPoint(x: rightMarginLineScreenX, y: marginHandleCenter.y)
        return hypot(point.x - center.x, point.y - center.y) <= 28
    }

    private func hitsGreenBox(_ point: CGPoint) -> Bool {
        greenBoxScreenFrame.insetBy(dx: -8, dy: -8).contains(point)
    }

    /// Pass ALL touches outside the Green Box and Green Margin Dot straight through to the
    /// upper overview document scroll view!
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, overviewClipRect.contains(point) else { return nil }
        if hitsMarginHandle(point) || hitsRightMarginHandle(point) || hitsGreenBox(point) {
            return self
        }
        return nil
    }

    /// V155 (P2): when the two grip hit-zones overlap (lines close together),
    /// the line whose X is NEAREST the touch wins — V154 always handed the
    /// touch to the RIGHT line, so "dragging one line dragged the other".
    private func nearestMarginLine(to point: CGPoint) -> MarginLine? {
        let inLeft = hitsMarginHandle(point)
        let inRight = hitsRightMarginHandle(point)
        if inLeft, inRight {
            let dLeft = abs(point.x - marginLineScreenX)
            let dRight = abs(point.x - rightMarginLineScreenX)
            return dLeft <= dRight ? .left : .right
        }
        if inLeft { return .left }
        if inRight { return .right }
        return nil
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let loc = gestureRecognizer.location(in: self)
        if gestureRecognizer === marginPan {
            return nearestMarginLine(to: loc) == .left
        }
        if gestureRecognizer === rightMarginPan {
            return nearestMarginLine(to: loc) == .right
        }
        if gestureRecognizer === boxPan {
            if hitsMarginHandle(loc) || hitsRightMarginHandle(loc) { return false }
            return hitsGreenBox(loc)
        }
        if gestureRecognizer === boxPinch {
            return hitsGreenBox(loc)
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if (gestureRecognizer === boxPan && otherGestureRecognizer === boxPinch) ||
           (gestureRecognizer === boxPinch && otherGestureRecognizer === boxPan) {
            return true
        }
        return false
    }

    @objc private func handleMarginPan(_ pan: UIPanGestureRecognizer) {
        let loc = pan.location(in: self)
        switch pan.state {
        case .began:
            activeDragMode = .margin
            UIView.animate(withDuration: 0.14) {
                self.marginHandleView.transform = CGAffineTransform(scaleX: 1.24, y: 1.24)
            }
            onDragMarginLineX?(loc.x)
        case .changed:
            onDragMarginLineX?(loc.x)
        case .ended, .cancelled, .failed:
            activeDragMode = .none
            UIView.animate(withDuration: 0.18) {
                self.marginHandleView.transform = .identity
            }
        default: break
        }
    }

    @objc private func handleRightMarginPan(_ pan: UIPanGestureRecognizer) {
        let loc = pan.location(in: self)
        switch pan.state {
        case .began:
            activeDragMode = .margin
            UIView.animate(withDuration: 0.14) {
                self.rightMarginHandleView.transform = CGAffineTransform(scaleX: 1.24, y: 1.24)
            }
            onDragRightMarginLineX?(loc.x)
        case .changed:
            onDragRightMarginLineX?(loc.x)
        case .ended, .cancelled, .failed:
            activeDragMode = .none
            UIView.animate(withDuration: 0.18) {
                self.rightMarginHandleView.transform = .identity
            }
        default: break
        }
    }

    @objc private func handleBoxPan(_ pan: UIPanGestureRecognizer) {
        let loc = pan.location(in: self)
        switch pan.state {
        case .began:
            onZoomBoxBegin?()
            activeDragMode = .box
            lastPanPoint = loc
        case .changed:
            let delta = CGPoint(x: loc.x - lastPanPoint.x, y: loc.y - lastPanPoint.y)
            lastPanPoint = loc
            onDragZoomBoxDelta?(delta)
        case .ended, .cancelled, .failed:
            activeDragMode = .none
            if boxPinch.state != .began && boxPinch.state != .changed { onZoomBoxEnd?() }
        default: break
        }
    }

    @objc private func handleBoxPinch(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            onZoomBoxBegin?()
            lastPinchScale = pinch.scale
        case .changed:
            let current = max(0.05, pinch.scale)
            let rel = current / max(0.05, lastPinchScale)
            lastPinchScale = current
            onPinchZoomBoxScale?(rel)
        case .ended, .cancelled, .failed:
            lastPinchScale = 1.0
            if boxPan.state != .began && boxPan.state != .changed { onZoomBoxEnd?() }
        default: break
        }
    }
}

// MARK: - Live In-Progress Stroke Layer Inside the Lower Zoom Area

final class ZoomLiveStrokeOverlayView: UIView {
    var drawHandler: ((CGContext, CGRect) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        drawHandler?(ctx, bounds)
    }
}

// MARK: - Complete Bottom Zoom View Panel (Upper Bar + Zoom Area + Lower Bar + Palm Rest)

final class ZoomViewPanelView: UIView, UIGestureRecognizerDelegate {
    static let upperBarHeight: CGFloat = 38
    static let lowerBarHeight: CGFloat = 32
    static let minZoomAreaHeight: CGFloat = 110

    /// V152 (P2 #7): The two draggable bars (Upper Bar + Lower Bar) resize the Zoom
    /// Area and the palm rest. Their heights ARE persisted across app restarts —
    /// only the zoom LEVEL inside the Zoom Area stays session-only.
    static let areaHeightDefaultsKey = "goodnotes.zoomPanelAreaHeight"
    static let palmRestDefaultsKey = "goodnotes.zoomPanelPalmRestHeight"

    // Layout dimensions owned & persisted across drags during the session
    var zoomAreaHeight: CGFloat = 220
    var palmRestHeight: CGFloat = 56

    /// V152 (P2 #7): Writes the CURRENT bar heights to app defaults. Called when a
    /// bar drag FINISHES — never mid-trim during a window resize, so only heights
    /// the user actually dragged to are remembered.
    func persistBarHeightsIfValid() {
        guard zoomAreaHeight >= Self.minZoomAreaHeight - 0.5,
              zoomAreaHeight.isFinite,
              palmRestHeight >= 0, palmRestHeight.isFinite else { return }
        UserDefaults.standard.set(Double(zoomAreaHeight), forKey: Self.areaHeightDefaultsKey)
        UserDefaults.standard.set(Double(palmRestHeight), forKey: Self.palmRestDefaultsKey)
    }

    var totalHeight: CGFloat {
        Self.upperBarHeight + zoomAreaHeight + Self.lowerBarHeight + palmRestHeight
    }

    // Callbacks into NotebookView
    var onShiftLeft: ((UIView, Bool) -> Void)?
    var onShiftRight: ((UIView, Bool) -> Void)?
    var onReturnLine: ((UIView, Bool) -> Void)?
    var onClose: ((UIView, Bool) -> Void)?
    var onMore: ((UIView, Bool) -> Void)?
    var onDismissBluePreview: ((UIView, Bool) -> Void)?
    var onHeightChanged: ((Bool) -> Void)?  // V105 (#10d): true when dragging lower bar (anchor top), false for upper bar
    var onZoomAreaGestureBegan: (() -> Void)?
    var onZoomAreaPanDelta: ((CGPoint) -> Void)?       // delta in zoomArea points (finger drag)
    var onZoomAreaPinch: ((CGFloat, CGPoint) -> Void)? // (relativeScale, anchorInZoomArea)
    var onZoomAreaGestureEnded: ((CGPoint) -> Void)?
    var onPencilBeganInZoomArea: ((UITouch, CGPoint, Bool) -> Void)?   // (touch, pointInZoomArea, inBluePreview)
    var onPencilMovedInZoomArea: ((UITouch, UIEvent?, CGPoint) -> Void)?
    var onPencilEndedInZoomArea: ((UITouch, CGPoint) -> Void)?
    var onPencilCancelledInZoomArea: ((UITouch) -> Void)?
    var onPencilHoverInZoomArea: ((CGPoint, Bool) -> Void)?            // (pointInZoomArea, active)
    /// Maximum allowed total height (so Upper Bar never overlaps Bar 3 + minimum overview).
    var maxTotalHeightProvider: (() -> CGFloat)?

    // Exposed subviews
    let upperBar = UIView()
    let zoomArea = UIView()
    let zoomCanvasStage = UIView()
    let committedImageView = UIImageView()
    /// V107 (#4): Native vector template & PencilKit tiled Retina projection surface inside
    /// Zoom Area — IDENTICAL to the normal canvas so writing, panning, and zooming stay
    /// razor-sharp at 120 FPS with ZERO low-res bitmap flicker or hover/stroke lag!
    let zoomPageTemplateView = PageTemplateBackgroundView(frame: .zero)
    /// V163: Second vector template surface for straddled two-page Zoom Views so the
    /// unfocused second page renders with crisp tiled vectors instead of a blurry bitmap.
    let secondaryZoomPageTemplateView = PageTemplateBackgroundView(frame: .zero)
    let zoomProjectionView = PencilKitProjectionView(frame: .zero)
    /// V114: Native Metal GPU Vector Canvas inside the Zoom Area — shares the exact same
    /// `MetalPageScene` as the main canvas for 120 FPS razor-sharp vector rendering!
    let metalZoomCanvasView = MetalVectorCanvasView(frame: .zero)
    let liveOverlay = ZoomLiveStrokeOverlayView(frame: .zero)
    let lowerBar = UIView()
    let palmRestView = UIView()

    // Upper bar grabber & buttons
    private let upperDivider = UIView()
    private let upperGrabber = UIView()
    private let leftButton = AccessoryButton(frame: .zero)
    private let rightButton = AccessoryButton(frame: .zero)
    private let enterButton = AccessoryButton(frame: .zero)
    private let closeButton = AccessoryButton(frame: .zero)
    private let moreButton = AccessoryButton(frame: .zero)

    // Lower bar grabber
    private let lowerTopDivider = UIView()
    private let lowerGrabber = UIView()

    // Auto-advance left-35% blue preview box
    private var previewWidthFraction: CGFloat = 0.35
    private let lowerReturnLines = CAShapeLayer()
    // V157 (P2): the two return lines marked SOLID inside the green
    // auto-advance strip (the box that was blue before V106) — the user
    // explicitly wants them "bei der mit der man weiter schreibt".
    private let autoAdvanceReturnLines = CAShapeLayer()
    private var autoAdvanceReturnDocRect: CGRect = .zero
    private var autoAdvanceReturnLeftX: CGFloat = 0
    private var autoAdvanceReturnRightX: CGFloat = 0
    private let bluePreviewContainer = UIView()
    private let bluePreviewImageView = UIImageView()
    private let blueTintOverlay = UIView()
    private let bluePreviewCloseButton = AccessoryButton(frame: .zero)
    private(set) var isBluePreviewVisible = false

    // Draw Shape incompatibility overlay
    private let drawShapeOverlay = UIView()
    private let drawShapeCard = UIView()
    private let drawShapeLabel = UILabel()
    var showsDrawShapeNotice = false {
        didSet {
            drawShapeOverlay.isHidden = !showsDrawShapeNotice
        }
    }

    // Gesture recognizers
    private lazy var upperBarDrag = UIPanGestureRecognizer(target: self, action: #selector(handleUpperBarDrag(_:)))
    private lazy var lowerBarDrag = UIPanGestureRecognizer(target: self, action: #selector(handleLowerBarDrag(_:)))
    private lazy var zoomPan = UIPanGestureRecognizer(target: self, action: #selector(handleZoomPan(_:)))
    private lazy var zoomPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleZoomPinch(_:)))

    func setFingerNavigationEnabled(_ enabled: Bool) {
        zoomPan.isEnabled = enabled
        zoomPinch.isEnabled = enabled
    }

    private var dragStartZoomH: CGFloat = 0
    private var dragStartPalmH: CGFloat = 0
    private var lastZoomPanPt: CGPoint = .zero
    /// V109 (#3): Tracks active finger count during `zoomPan` so lifting 1 of 2 fingers
    /// at the end of a simultaneous pinch+pan re-anchors cleanly without shifting the viewport.
    private var lastZoomPanTouchCount: Int = 0
    private var lastZoomPinchScale: CGFloat = 1.0
    private var activePencilTouch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        setupUI()
        applyTheme()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: Self, _) in
            v.applyTheme()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func setupUI() {
        // 1. Upper Bar
        upperBar.layer.shadowColor = UIColor.black.cgColor
        upperBar.layer.shadowOpacity = 0.14
        upperBar.layer.shadowRadius = 8
        upperBar.layer.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(upperBar)

        upperDivider.isUserInteractionEnabled = false
        upperBar.addSubview(upperDivider)

        upperGrabber.layer.cornerRadius = 2.5
        upperGrabber.isUserInteractionEnabled = false
        upperBar.addSubview(upperGrabber)

        let symCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        func configureNavBtn(_ btn: AccessoryButton, symbol: String, label: String, action: Selector) {
            btn.setImage(UIImage(systemName: symbol, withConfiguration: symCfg), for: .normal)
            btn.restingColor = .clear
            btn.hoverSurfaceColor = UIColor.label.withAlphaComponent(0.10)
            btn.pressedSurfaceColor = UIColor.label.withAlphaComponent(0.18)
            btn.layer.cornerRadius = 8
            btn.animatePressScale = true
            btn.accessibilityLabel = label
            btn.imageView?.contentMode = .scaleAspectFit
            btn.addTarget(self, action: action, for: .touchUpInside)
            upperBar.addSubview(btn)
        }
        configureNavBtn(leftButton, symbol: "arrow.left", label: "Nach links", action: #selector(leftTapped))
        configureNavBtn(rightButton, symbol: "arrow.right", label: "Nach rechts", action: #selector(rightTapped))
        configureNavBtn(enterButton, symbol: "return", label: "Neue Zeile", action: #selector(enterTapped))
        configureNavBtn(closeButton, symbol: "xmark", label: "Zoomansicht schließen", action: #selector(closeTapped))
        configureNavBtn(moreButton, symbol: "ellipsis", label: "Mehr", action: #selector(moreTapped))

        let bothTypes: [NSNumber] = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        upperBarDrag.allowedTouchTypes = bothTypes
        upperBarDrag.delegate = self
        upperBar.addGestureRecognizer(upperBarDrag)

        // 2. Zoom Area
        zoomArea.clipsToBounds = true
        zoomArea.isMultipleTouchEnabled = true
        addSubview(zoomArea)

        zoomCanvasStage.backgroundColor = .clear
        zoomCanvasStage.clipsToBounds = true
        zoomCanvasStage.isUserInteractionEnabled = false
        zoomArea.addSubview(zoomCanvasStage)

        committedImageView.contentMode = .scaleToFill
        committedImageView.isUserInteractionEnabled = false
        zoomCanvasStage.addSubview(committedImageView)

        secondaryZoomPageTemplateView.isUserInteractionEnabled = false
        secondaryZoomPageTemplateView.isHidden = true
        zoomCanvasStage.addSubview(secondaryZoomPageTemplateView)

        zoomPageTemplateView.isUserInteractionEnabled = false
        zoomCanvasStage.addSubview(zoomPageTemplateView)

        zoomProjectionView.isUserInteractionEnabled = false
        zoomProjectionView.coordinateHostView = zoomArea
        zoomCanvasStage.addSubview(zoomProjectionView)

        metalZoomCanvasView.isUserInteractionEnabled = false
        metalZoomCanvasView.isHidden = true
        zoomCanvasStage.addSubview(metalZoomCanvasView)

        zoomArea.addSubview(liveOverlay)
        lowerReturnLines.strokeColor = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 0.92).cgColor
        lowerReturnLines.lineWidth = 2.5
        lowerReturnLines.fillColor = UIColor.clear.cgColor
        zoomArea.layer.addSublayer(lowerReturnLines)

        // Left-35% Rich Green Auto-Advance Preview Overlay (matches overview zoom box green, never pale)
        let previewDarkGreen = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 1)
        bluePreviewContainer.isHidden = true
        bluePreviewContainer.clipsToBounds = true
        bluePreviewContainer.layer.borderWidth = 2.2
        bluePreviewContainer.layer.borderColor = previewDarkGreen.cgColor
        bluePreviewContainer.isUserInteractionEnabled = true
        zoomArea.addSubview(bluePreviewContainer)

        bluePreviewImageView.contentMode = .scaleToFill
        bluePreviewImageView.isUserInteractionEnabled = false
        bluePreviewContainer.addSubview(bluePreviewImageView)

        blueTintOverlay.backgroundColor = previewDarkGreen.withAlphaComponent(0.28)
        blueTintOverlay.isUserInteractionEnabled = false
        bluePreviewContainer.addSubview(blueTintOverlay)

        // V163: Add `autoAdvanceReturnLines` AFTER `bluePreviewImageView` & `blueTintOverlay`
        // (and with elevated `zPosition`) so the opaque preview paper never covers them!
        autoAdvanceReturnLines.strokeColor = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 0.92).cgColor
        autoAdvanceReturnLines.lineWidth = 2.5
        autoAdvanceReturnLines.fillColor = UIColor.clear.cgColor
        autoAdvanceReturnLines.zPosition = 50
        bluePreviewContainer.layer.addSublayer(autoAdvanceReturnLines)

        let closePreviewCfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        bluePreviewCloseButton.setImage(UIImage(systemName: "xmark", withConfiguration: closePreviewCfg), for: .normal)
        bluePreviewCloseButton.tintColor = .white
        bluePreviewCloseButton.restingColor = previewDarkGreen.withAlphaComponent(0.88)
        bluePreviewCloseButton.hoverSurfaceColor = previewDarkGreen
        bluePreviewCloseButton.pressedSurfaceColor = previewDarkGreen.withAlphaComponent(0.70)
        bluePreviewCloseButton.layer.cornerRadius = 12
        bluePreviewCloseButton.layer.zPosition = 60
        bluePreviewCloseButton.animatePressScale = true
        bluePreviewCloseButton.accessibilityLabel = "Vorschau schließen"
        bluePreviewCloseButton.addTarget(self, action: #selector(dismissBluePreviewTapped), for: .touchUpInside)
        bluePreviewContainer.addSubview(bluePreviewCloseButton)

        // Draw Shape warning overlay
        drawShapeOverlay.isHidden = true
        drawShapeOverlay.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
        drawShapeOverlay.isUserInteractionEnabled = true
        zoomArea.addSubview(drawShapeOverlay)

        drawShapeCard.layer.cornerRadius = 14
        drawShapeCard.layer.borderWidth = 1
        drawShapeOverlay.addSubview(drawShapeCard)

        drawShapeLabel.text = "Wähle ein anderes Tool. Draw Shape ist hier nicht geeignet."
        drawShapeLabel.font = AppTheme.futuraDemi(15)
        drawShapeLabel.textAlignment = .center
        drawShapeLabel.numberOfLines = 0
        drawShapeCard.addSubview(drawShapeLabel)

        // Finger-only pan & pinch inside Zoom Area (Apple Pencil writes directly!)
        let fingerOnly = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        zoomPan.allowedTouchTypes = fingerOnly
        zoomPan.maximumNumberOfTouches = 2
        zoomPan.delegate = self
        zoomArea.addGestureRecognizer(zoomPan)

        zoomPinch.allowedTouchTypes = fingerOnly
        zoomPinch.delegate = self
        zoomArea.addGestureRecognizer(zoomPinch)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleZoomHover(_:)))
        zoomArea.addGestureRecognizer(hover)

        // 3. Lower Bar
        addSubview(lowerBar)
        lowerTopDivider.isUserInteractionEnabled = false
        lowerBar.addSubview(lowerTopDivider)
        lowerGrabber.layer.cornerRadius = 2.5
        lowerGrabber.isUserInteractionEnabled = false
        lowerBar.addSubview(lowerGrabber)

        lowerBarDrag.allowedTouchTypes = bothTypes
        lowerBar.addGestureRecognizer(lowerBarDrag)

        // 4. Palm-Rest Dead Zone (solid gray, absorbs ALL touches)
        palmRestView.isUserInteractionEnabled = true
        addSubview(palmRestView)
    }

    func applyTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let barColor = dark ? UIColor(white: 0.17, alpha: 1) : UIColor(white: 0.87, alpha: 1)
        let palmColor = dark ? UIColor(white: 0.14, alpha: 1) : UIColor(white: 0.84, alpha: 1)
        let grabberColor = dark ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.60, alpha: 1)
        let dividerColor = dark ? UIColor(white: 0.28, alpha: 1) : UIColor(white: 0.74, alpha: 1)
        let iconTint = dark ? UIColor.white : UIColor(white: 0.14, alpha: 1)

        upperBar.backgroundColor = barColor
        lowerBar.backgroundColor = barColor
        palmRestView.backgroundColor = palmColor
        upperGrabber.backgroundColor = grabberColor
        lowerGrabber.backgroundColor = grabberColor
        upperDivider.backgroundColor = dividerColor
        lowerTopDivider.backgroundColor = dividerColor

        for btn in [leftButton, rightButton, enterButton, closeButton, moreButton] {
            btn.tintColor = iconTint
        }
        // V105 (#10h): Apply official B03 icons (Black in Light Mode, White in Dark Mode)
        let suffix = dark ? "White" : "Black"
        func applyB03Icon(_ btn: AccessoryButton, baseName: String, fallbackSymbol: String) {
            if let raw = UIImage(named: "\(baseName)\(suffix)", in: .module, compatibleWith: nil) {
                let scaled = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                    raw.draw(in: CGRect(x: 0, y: 0, width: 20, height: 20))
                }.withRenderingMode(.alwaysOriginal)
                btn.setImage(scaled, for: .normal)
            } else {
                btn.setImage(UIImage(systemName: fallbackSymbol,
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
                             for: .normal)
            }
        }
        applyB03Icon(leftButton, baseName: "B03ArrowLeft", fallbackSymbol: "arrow.left")
        applyB03Icon(rightButton, baseName: "B03ArrowRight", fallbackSymbol: "arrow.right")
        applyB03Icon(enterButton, baseName: "B03EnterArrow", fallbackSymbol: "return")
        applyB03Icon(moreButton, baseName: "B03MoreDots", fallbackSymbol: "ellipsis")
        // V106 (#6): Official G07 close icons (`g07-schliessen-schwarz/weiss.png`) on Zoom Area & Blue Box!
        applyB03Icon(closeButton, baseName: "G07Close", fallbackSymbol: "xmark")
        if let rawBlueClose = UIImage(named: "G07CloseWhite", in: .module, compatibleWith: nil) {
            let scaled = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14)).image { _ in
                rawBlueClose.draw(in: CGRect(x: 0, y: 0, width: 14, height: 14))
            }.withRenderingMode(.alwaysOriginal)
            bluePreviewCloseButton.setImage(scaled, for: .normal)
        }
        zoomArea.backgroundColor = dark
            ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
            : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)
        drawShapeCard.backgroundColor = AppTheme.surface
        drawShapeCard.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        drawShapeLabel.textColor = AppTheme.ink
    }

    func updateNavigationAvailability(canLeft: Bool, canRight: Bool) {
        leftButton.isEnabled = canLeft
        leftButton.alpha = canLeft ? 1.0 : 0.30
        rightButton.isEnabled = canRight
        rightButton.alpha = canRight ? 1.0 : 0.30
    }

    /// V106 (#6): Smooth brief fade in/out for the Blue Auto-Advance box, plus smooth internal
    /// slide whenever the preview shifts after a completed stroke (ZERO live-stroke lag!).
    func setBluePreview(visible: Bool, image: UIImage?,
                        animated: Bool = true,
                        slideDirection: CGPoint = .zero,
                        panDeltaPoints: CGPoint = .zero) {
        let wasVisible = isBluePreviewVisible
        isBluePreviewVisible = visible

        if !visible {
            autoAdvanceReturnLines.path = nil
            guard wasVisible || !bluePreviewContainer.isHidden else {
                bluePreviewImageView.image = nil
                return
            }
            if animated {
                UIView.animate(withDuration: 0.16, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                    self.bluePreviewContainer.alpha = 0
                    self.bluePreviewContainer.transform = CGAffineTransform(translationX: -8, y: 0)
                } completion: { _ in
                    if !self.isBluePreviewVisible {
                        self.bluePreviewContainer.isHidden = true
                        self.bluePreviewContainer.transform = .identity
                        self.bluePreviewImageView.image = nil
                    }
                }
            } else {
                bluePreviewContainer.layer.removeAllAnimations()
                bluePreviewContainer.alpha = 0
                bluePreviewContainer.transform = .identity
                bluePreviewContainer.isHidden = true
                bluePreviewImageView.image = nil
            }
            return
        }

        layoutBluePreview()

        if !wasVisible || bluePreviewContainer.isHidden {
            bluePreviewImageView.layer.removeAllAnimations()
            bluePreviewImageView.transform = .identity
            bluePreviewImageView.image = image
            bluePreviewContainer.isHidden = false
            layoutBluePreview()
            if animated {
                bluePreviewContainer.alpha = 0
                bluePreviewContainer.transform = CGAffineTransform(translationX: -10, y: 0)
                UIView.animate(withDuration: 0.18, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                    self.bluePreviewContainer.alpha = 1
                    self.bluePreviewContainer.transform = .identity
                }
            } else {
                bluePreviewContainer.alpha = 1
                bluePreviewContainer.transform = .identity
            }
            refreshAutoAdvanceReturnLines()
            return
        }

        // V116 (#7): After a jump the box moves by an exact document delta. The NEW slice is
        // therefore rendered for the new position; starting it at the OLD position and gliding
        // to zero (while the previous frame simply fades) makes the content pan continuously
        // instead of appearing to slide in from an unrelated place further left.
        if animated && (abs(panDeltaPoints.x) > 0.5 || abs(panDeltaPoints.y) > 0.5),
           let oldImg = bluePreviewImageView.image,
           bluePreviewContainer.bounds.width > 10 {
            let outgoing = UIImageView(frame: bluePreviewImageView.frame)
            outgoing.image = oldImg
            outgoing.contentMode = .scaleToFill
            outgoing.isUserInteractionEnabled = false
            bluePreviewContainer.insertSubview(outgoing, aboveSubview: bluePreviewImageView)

            bluePreviewImageView.layer.removeAllAnimations()
            bluePreviewImageView.image = image
            bluePreviewImageView.transform = CGAffineTransform(translationX: panDeltaPoints.x,
                                                               y: panDeltaPoints.y)
            UIView.animate(withDuration: 0.26, delay: 0,
                           usingSpringWithDamping: 1.0, initialSpringVelocity: 0.05,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                outgoing.alpha = 0
                self.bluePreviewImageView.transform = .identity
            } completion: { _ in
                outgoing.removeFromSuperview()
            }
            refreshAutoAdvanceReturnLines()
            return
        }

        // Already visible: smoothly slide content inside the blue box after each completed stroke!
        if animated && (abs(slideDirection.x) > 0.01 || abs(slideDirection.y) > 0.01),
           let oldImg = bluePreviewImageView.image,
           bluePreviewContainer.bounds.width > 10 {
            let dx = max(-1, min(1, slideDirection.x)) * min(bluePreviewContainer.bounds.width * 0.42, 72)
            let dy = max(-1, min(1, slideDirection.y)) * min(bluePreviewContainer.bounds.height * 0.35, 52)
            let outgoing = UIImageView(frame: bluePreviewImageView.frame)
            outgoing.image = oldImg
            outgoing.contentMode = .scaleToFill
            outgoing.isUserInteractionEnabled = false
            bluePreviewContainer.insertSubview(outgoing, aboveSubview: bluePreviewImageView)

            bluePreviewImageView.layer.removeAllAnimations()
            bluePreviewImageView.image = image
            bluePreviewImageView.transform = CGAffineTransform(translationX: dx, y: dy)
            UIView.animate(withDuration: 0.22, delay: 0,
                           usingSpringWithDamping: 0.94, initialSpringVelocity: 0.18,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                outgoing.transform = CGAffineTransform(translationX: -dx, y: -dy)
                outgoing.alpha = 0
                self.bluePreviewImageView.transform = .identity
            } completion: { _ in
                outgoing.removeFromSuperview()
            }
        } else {
            bluePreviewImageView.image = image
        }
        refreshAutoAdvanceReturnLines()
    }

    /// V106 (#6) / V107 (#4): Immediate swap with ZERO animation (used by Enter button
    /// AND when writing inside the Blue Auto-Advance box!).
    func setCommittedImageImmediate(_ newImage: UIImage?) {
        zoomCanvasStage.layer.removeAllAnimations()
        zoomCanvasStage.transform = .identity
        committedImageView.layer.removeAllAnimations()
        committedImageView.transform = .identity
        committedImageView.image = newImage
    }

    /// V105 (#10f) / V106 (#6) / V107 (#4): Fluid directional slide transition for Left/Right arrows.
    /// `direction`: +1 when moving right (content slides left), -1 when moving left (content slides right).
    func animateHorizontalShift(direction: CGFloat, newImage: UIImage?) {
        let slideDist = min(zoomArea.bounds.width * 0.48, 240)
        // V116 (#7): The Metal vector stage renders live and must not be swapped for a
        // bitmap snapshot — animate ONLY its transform so the arrows read as a real pan.
        if !metalZoomCanvasView.isHidden, zoomArea.bounds.width > 20 {
            committedImageView.image = newImage
            zoomCanvasStage.layer.removeAllAnimations()
            // New content enters from the same side as the CG snapshot path below
            // (`+direction`), so a right-arrow pan reads right-to-left in both modes.
            zoomCanvasStage.transform = CGAffineTransform(translationX: direction * slideDist * 0.55,
                                                         y: 0)
            UIView.animate(withDuration: 0.26, delay: 0,
                           usingSpringWithDamping: 1.0, initialSpringVelocity: 0.06,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.zoomCanvasStage.transform = .identity
            }
            return
        }
        if zoomArea.bounds.width > 20, let snap = zoomCanvasStage.snapshotView(afterScreenUpdates: false) {
            snap.frame = zoomCanvasStage.frame
            snap.isUserInteractionEnabled = false
            zoomArea.insertSubview(snap, aboveSubview: zoomCanvasStage)

            committedImageView.image = newImage
            zoomCanvasStage.layer.removeAllAnimations()
            zoomCanvasStage.transform = CGAffineTransform(translationX: direction * slideDist, y: 0)
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.96, initialSpringVelocity: 0.15,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                snap.transform = CGAffineTransform(translationX: -direction * slideDist, y: 0)
                snap.alpha = 0
                self.zoomCanvasStage.transform = .identity
            } completion: { _ in
                snap.removeFromSuperview()
            }
        } else {
            committedImageView.image = newImage
        }
    }

    /// V107 (#4): Updates crisp Retina preview image inside the Blue Box once async render finishes.
    func updateBluePreviewImageIfVisible(_ image: UIImage?) {
        guard isBluePreviewVisible, let image else { return }
        bluePreviewImageView.image = image
    }

    func refreshLiveOverlay() {
        liveOverlay.setNeedsDisplay()
    }

    func updateReturnLines(left: CGFloat, right: CGFloat, pageMinY: CGFloat, pageMaxY: CGFloat,
                           docRect: CGRect, previewFraction: CGFloat) {
        previewWidthFraction = max(0, min(0.35, previewFraction))
        layoutBluePreview()
        let w = zoomArea.bounds.width, h = zoomArea.bounds.height
        guard docRect.width > 0, docRect.height > 0, w > 0, h > 0 else { lowerReturnLines.path = nil; return }
        let y1 = max(0, (pageMinY - docRect.minY) / docRect.height * h)
        let y2 = min(h, (pageMaxY - docRect.minY) / docRect.height * h)
        // V161: a degenerate Y span (the box sits off the annotated line) must
        // NOT wipe the lines — they draw at full height instead.
        let lineTop = y2 > y1 ? y1 : 0
        let lineBottom = y2 > y1 ? y2 : h
        let path = UIBezierPath()
        // V161 — ONE mapping rule for EVERY return-line surface (visible-area
        // canvas AND advance strip, shared via `solidReturnLineX`): true
        // position inside the shown slice, otherwise pinned to the matching
        // slice edge. Both lines are ALWAYS solid and ALWAYS visible here —
        // "im Sichtbereichs-Kasten sind sie komplett weg ... da sollen sie
        // bleiben ganz normal" is impossible by construction now.
        if let px = solidReturnLineX(documentX: left, docRect: docRect, width: w, pinLeft: true) {
            path.move(to: CGPoint(x: px, y: lineTop))
            path.addLine(to: CGPoint(x: px, y: lineBottom))
        }
        if let px = solidReturnLineX(documentX: right, docRect: docRect, width: w, pinLeft: false) {
            path.move(to: CGPoint(x: px, y: lineTop))
            path.addLine(to: CGPoint(x: px, y: lineBottom))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lowerReturnLines.frame = zoomArea.bounds
        lowerReturnLines.path = path.cgPath
        CATransaction.commit()
    }

    /// V161: the single solid-line X mapping used by the visible-area canvas
    /// and the advance strip. A line draws at its TRUE document position when
    /// that position projects inside the shown slice; otherwise it pins to the
    /// matching slice edge (a left line to the left edge, a right line to the
    /// right edge). Never dashed, never missing. A line whose document X lies
    /// on the far, wrong side of the slice (left line far RIGHT of it, or a
    /// right line far LEFT of it) does not belong to this surface at all and
    /// is skipped.
    private func solidReturnLineX(documentX: CGFloat, docRect: CGRect, width: CGFloat,
                                  pinLeft: Bool) -> CGFloat? {
        guard width > 2.5, docRect.width > 0.0001 else { return nil }
        let px = (documentX - docRect.minX) / docRect.width * width
        if pinLeft {
            guard px <= width else { return nil }
        } else {
            guard px >= 0 else { return nil }
        }
        // Keep the 2.5 pt stroke fully inside the clipped surface.
        return min(max(px, 1.25), width - 1.25)
    }

    private func layoutBluePreview() {
        let w = zoomArea.bounds.width
        let h = zoomArea.bounds.height
        let pw = floor(w * previewWidthFraction)
        bluePreviewContainer.frame = CGRect(x: 0, y: 0, width: pw, height: h)
        bluePreviewImageView.frame = bluePreviewContainer.bounds
        blueTintOverlay.frame = bluePreviewContainer.bounds
        bluePreviewCloseButton.isHidden = pw < 38
        bluePreviewCloseButton.setRestingFrame(CGRect(x: max(4, pw - 30), y: 6, width: 24, height: 24))
        refreshAutoAdvanceReturnLines()
    }

    /// V157 (P2): marks the two return lines SOLID inside the green
    /// auto-advance strip — exactly where writing continues. The document-X
    /// positions are mapped through the strip's preview document rect.
    func updateAutoAdvanceReturnLines(docRect: CGRect, leftX: CGFloat, rightX: CGFloat) {
        autoAdvanceReturnDocRect = docRect
        autoAdvanceReturnLeftX = leftX
        autoAdvanceReturnRightX = rightX
        refreshAutoAdvanceReturnLines()
    }

    private func refreshAutoAdvanceReturnLines() {
        // V158 (P2): the `!bluePreviewContainer.isHidden` guard is GONE. On the
        // FIRST stroke of a show session the path refresh ran while the strip
        // was still hidden (it is unhidden only AFTER `layoutBluePreview`), so
        // the guard wiped the lines and nothing ever redrew them — the user
        // saw the green preview box WITHOUT its return lines until a second
        // stroke. The bounds check below is the real safety net: a container
        // with a valid frame always gets its solid lines.
        //
        // V159 (P2) — THE fix for the four versions of "BEIDE müssen in der
        // grünen Box sichtbar sein": the old mapping drew a line ONLY when its
        // document-X fell INSIDE the narrow preview slice — but the slice hugs
        // the last written ink (or the next line's start), so in practice
        // NEITHER margin ever fell inside it and the green box stayed empty
        // ("in der Vorschub-Schreib-Kasten sind sie auch noch nicht!"). Now
        // BOTH return lines are ALWAYS drawn, SOLID (never dashed): at their
        // TRUE position when they fall inside the slice, otherwise anchored at
        // the matching strip edge — the left line at the left edge when it
        // lies behind the slice, the right line at the right edge when it lies
        // ahead of it ("das Zeilenende liegt jenseits dieser Kante"). The
        // next-line preview keeps its true left-margin position, and the right
        // line slides to its true position as soon as the slice reaches it.
        guard isBluePreviewVisible,
              autoAdvanceReturnDocRect.width > 0.0001 else {
            autoAdvanceReturnLines.path = nil
            return
        }
        let w = bluePreviewContainer.bounds.width
        let h = bluePreviewContainer.bounds.height
        guard w > 2.5, h > 1 else {
            autoAdvanceReturnLines.path = nil
            return
        }
        let path = UIBezierPath()
        // V161: the SAME shared rule as the visible-area canvas
        // (`solidReturnLineX`) — one system for both boxes, no exceptions.
        // LEFT line: true inside, else the left edge (it lies behind the
        // slice). RIGHT line: true inside, else the right edge (it lies ahead
        // of it) — including while the preview shows the NEXT line.
        func addSolidLine(documentX: CGFloat, pinLeft: Bool) {
            let x = solidReturnLineX(documentX: documentX,
                                     docRect: autoAdvanceReturnDocRect,
                                     width: w, pinLeft: pinLeft)
                ?? (pinLeft ? 1.25 : max(1.25, w - 1.25))
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: h))
        }
        addSolidLine(documentX: autoAdvanceReturnLeftX, pinLeft: true)
        addSolidLine(documentX: autoAdvanceReturnRightX, pinLeft: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if autoAdvanceReturnLines.superlayer !== bluePreviewContainer.layer {
            bluePreviewContainer.layer.addSublayer(autoAdvanceReturnLines)
        }
        bluePreviewContainer.bringSubviewToFront(bluePreviewCloseButton)
        autoAdvanceReturnLines.zPosition = 50
        autoAdvanceReturnLines.frame = bluePreviewContainer.bounds
        autoAdvanceReturnLines.path = path.cgPath
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let ubH = Self.upperBarHeight
        let lbH = Self.lowerBarHeight

        upperBar.frame = CGRect(x: 0, y: 0, width: w, height: ubH)
        upperDivider.frame = CGRect(x: 0, y: 0, width: w, height: 0.8)

        // V105 (#10h): Square upper-bar buttons (30x30) with official B03 icons
        let btnSide: CGFloat = 30
        let btnGap: CGFloat = 5
        let buttons = [leftButton, rightButton, enterButton, closeButton, moreButton]
        let buttonsTotalW = CGFloat(buttons.count) * btnSide + CGFloat(buttons.count - 1) * btnGap
        let buttonsStartX = max(8, w - 10 - buttonsTotalW)
        for (idx, btn) in buttons.enumerated() {
            let x = buttonsStartX + CGFloat(idx) * (btnSide + btnGap)
            btn.setRestingFrame(CGRect(x: x, y: (ubH - btnSide) * 0.5, width: btnSide, height: btnSide))
        }

        let grabW: CGFloat = 46
        let idealGrabX = (w - grabW) * 0.5
        let clampedGrabX = min(idealGrabX, max(12, buttonsStartX - grabW - 10))
        upperGrabber.frame = CGRect(x: clampedGrabX, y: (ubH - 5) * 0.5, width: grabW, height: 5)

        zoomArea.frame = CGRect(x: 0, y: ubH, width: w, height: max(1, zoomAreaHeight))
        zoomCanvasStage.frame = zoomArea.bounds
        zoomPageTemplateView.layer.masksToBounds = true
        secondaryZoomPageTemplateView.layer.masksToBounds = true
        committedImageView.frame = zoomCanvasStage.bounds
        metalZoomCanvasView.frame = zoomCanvasStage.bounds
        liveOverlay.frame = zoomArea.bounds
        // V158 (P2): ALWAYS relayout the green preview strip — the old
        // `isBluePreviewVisible` gate skipped the frame refresh while the
        // strip was hidden, so after a rotation/resize the strip (and its
        // solid return lines) was laid out against a stale frame on the next
        // show. `refreshAutoAdvanceReturnLines` clears the lines itself while
        // hidden, so this is safe in every state.
        layoutBluePreview()

        drawShapeOverlay.frame = zoomArea.bounds
        let cardW = min(max(220, w - 36), 440)
        let labelH = ceil(drawShapeLabel.sizeThatFits(CGSize(width: cardW - 32, height: 120)).height)
        let cardH = labelH + 28
        drawShapeCard.frame = CGRect(x: (w - cardW) * 0.5,
                                     y: (zoomArea.bounds.height - cardH) * 0.5,
                                     width: cardW, height: cardH)
        drawShapeLabel.frame = drawShapeCard.bounds.insetBy(dx: 16, dy: 12)

        let lowerY = ubH + zoomAreaHeight
        lowerBar.frame = CGRect(x: 0, y: lowerY, width: w, height: lbH)
        lowerTopDivider.frame = CGRect(x: 0, y: 0, width: w, height: 0.8)
        lowerGrabber.frame = CGRect(x: (w - grabW) * 0.5, y: (lbH - 5) * 0.5, width: grabW, height: 5)

        let palmY = lowerY + lbH
        palmRestView.frame = CGRect(x: 0, y: palmY, width: w, height: max(0, bounds.height - palmY))
    }

    // MARK: - Button Actions

    @objc private func leftTapped() { onShiftLeft?(leftButton, leftButton.wasPressedByPencil) }
    @objc private func rightTapped() { onShiftRight?(rightButton, rightButton.wasPressedByPencil) }
    @objc private func enterTapped() { onReturnLine?(enterButton, enterButton.wasPressedByPencil) }
    @objc private func closeTapped() { onClose?(closeButton, closeButton.wasPressedByPencil) }
    @objc private func moreTapped() { onMore?(moreButton, moreButton.wasPressedByPencil) }
    @objc private func dismissBluePreviewTapped() {
        onDismissBluePreview?(bluePreviewCloseButton, bluePreviewCloseButton.wasPressedByPencil)
    }

    // MARK: - Upper Bar & Lower Bar Resizing

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === upperBarDrag {
            let loc = gestureRecognizer.location(in: upperBar)
            for btn in [leftButton, rightButton, enterButton, closeButton, moreButton] {
                if btn.frame.insetBy(dx: -4, dy: -4).contains(loc) { return false }
            }
            return true
        }
        if gestureRecognizer === zoomPan || gestureRecognizer === zoomPinch {
            return !showsDrawShapeNotice
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if (gestureRecognizer === zoomPan && otherGestureRecognizer === zoomPinch) ||
           (gestureRecognizer === zoomPinch && otherGestureRecognizer === zoomPan) {
            return true
        }
        return false
    }

    @objc private func handleUpperBarDrag(_ pan: UIPanGestureRecognizer) {
        let dy = pan.translation(in: superview ?? self).y
        switch pan.state {
        case .began:
            dragStartZoomH = zoomAreaHeight
            dragStartPalmH = palmRestHeight
        case .changed:
            // Dragging UP (dy < 0) increases totalHeight; dragging DOWN (dy > 0) decreases totalHeight.
            let maxTotal = maxTotalHeightProvider?() ?? 560
            let minTotal = Self.upperBarHeight + Self.minZoomAreaHeight + Self.lowerBarHeight
            let startTotal = Self.upperBarHeight + dragStartZoomH + Self.lowerBarHeight + dragStartPalmH
            let desiredTotal = max(minTotal, min(maxTotal, startTotal - dy))
            let delta = desiredTotal - startTotal
            // Move Upper Bar + Zoom Area + Lower Bar together first (adjusting palmRestHeight).
            // Once palmRestHeight hits 0 (Lower Bar reaches bottom of screen), Lower Bar stays
            // pinned at bottom and Zoom Area shrinks down to minZoomAreaHeight!
            var newPalm = dragStartPalmH + delta
            var newZoom = dragStartZoomH
            if newPalm < 0 {
                newZoom = max(Self.minZoomAreaHeight, dragStartZoomH + newPalm)
                newPalm = 0
            }
            let maxZoom = max(Self.minZoomAreaHeight, maxTotal - Self.upperBarHeight - Self.lowerBarHeight - newPalm)
            newZoom = min(newZoom, maxZoom)
            zoomAreaHeight = newZoom
            palmRestHeight = newPalm
            onHeightChanged?(false)
        default:
            // V152 (P2 #7): Remember how high the user dragged the two bars so the
            // Zoom View restores exactly this layout after an app restart.
            persistBarHeightsIfValid()
        }
    }

    @objc private func handleLowerBarDrag(_ pan: UIPanGestureRecognizer) {
        let dy = pan.translation(in: superview ?? self).y
        switch pan.state {
        case .began:
            dragStartZoomH = zoomAreaHeight
            dragStartPalmH = palmRestHeight
        case .changed:
            // Upper Bar stays fixed at its current Y; Lower Bar slides between bottom screen edge
            // (palmRestHeight = 0) and the minimum Zoom Area height!
            let fixedSum = dragStartZoomH + dragStartPalmH
            let maxPalm = max(0, fixedSum - Self.minZoomAreaHeight)
            let newPalm = max(0, min(maxPalm, dragStartPalmH - dy))
            let newZoom = max(Self.minZoomAreaHeight, fixedSum - newPalm)
            palmRestHeight = newPalm
            zoomAreaHeight = newZoom
            onHeightChanged?(true)
        default:
            // V152 (P2 #7): Persist the finished Lower-Bar drag (see Upper Bar).
            persistBarHeightsIfValid()
        }
    }

    // MARK: - Finger Pan & Pinch Inside Zoom Area

    @objc private func handleZoomPan(_ pan: UIPanGestureRecognizer) {
        let loc = pan.location(in: zoomArea)
        let touches = pan.numberOfTouches
        switch pan.state {
        case .began:
            onZoomAreaGestureBegan?()
            lastZoomPanPt = loc
            lastZoomPanTouchCount = touches
        case .changed:
            // V109 (#3): Re-anchor whenever the active finger count changes (e.g. lifting
            // 1 of 2 fingers at the end of a simultaneous pinch) so the midpoint->single-finger
            // jump never shifts the Zoom View viewport.
            if touches != lastZoomPanTouchCount || lastZoomPanTouchCount == 0 {
                lastZoomPanPt = loc
                lastZoomPanTouchCount = touches
                return
            }
            let delta = CGPoint(x: loc.x - lastZoomPanPt.x, y: loc.y - lastZoomPanPt.y)
            lastZoomPanPt = loc
            onZoomAreaPanDelta?(delta)
        case .ended, .cancelled, .failed:
            lastZoomPanTouchCount = 0
            if zoomPinch.state != .began && zoomPinch.state != .changed {
                onZoomAreaGestureEnded?(pan.state == .ended ? pan.velocity(in: zoomArea) : .zero)
            }
        default: break
        }
    }

    @objc private func handleZoomPinch(_ pinch: UIPinchGestureRecognizer) {
        let anchor = pinch.location(in: zoomArea)
        switch pinch.state {
        case .began:
            onZoomAreaGestureBegan?()
            lastZoomPinchScale = pinch.scale
        case .changed:
            let current = max(0.05, pinch.scale)
            let rel = current / max(0.05, lastZoomPinchScale)
            lastZoomPinchScale = current
            onZoomAreaPinch?(rel, anchor)
        case .ended, .cancelled, .failed:
            lastZoomPinchScale = 1.0
            // Force simultaneous pan recognizer to re-anchor cleanly on any remaining finger.
            lastZoomPanTouchCount = 0
            if zoomPan.state != .began && zoomPan.state != .changed {
                onZoomAreaGestureEnded?(.zero)
            }
        default: break
        }
    }

    @objc private func handleZoomHover(_ hover: UIHoverGestureRecognizer) {
        let loc = hover.location(in: zoomArea)
        let active = (hover.state == .began || hover.state == .changed) &&
            zoomArea.bounds.contains(loc) && !showsDrawShapeNotice
        onPencilHoverInZoomArea?(loc, active)
    }

    // MARK: - Apple Pencil Drawing Directly Inside Zoom Area (Palm Rest Absorbs Everything)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            // V184 (#2): Match pre-V177 Apple Pencil-only drawing gate so finger pan/zoom
            // gestures inside the Zoom View are never hijacked by capacitive touch classification.
            guard touch.type == .pencil else { continue }
            AppSettingsStore.shared.recordApplePencilInputIfNeeded()
            let locInZoom = touch.location(in: zoomArea)
            guard !showsDrawShapeNotice, zoomArea.bounds.contains(locInZoom) else { continue }
            // Do not intercept taps on the blue preview's own close button.
            if isBluePreviewVisible {
                let locInBlue = touch.location(in: bluePreviewContainer)
                if !bluePreviewCloseButton.isHidden && bluePreviewCloseButton.frame.insetBy(dx: -6, dy: -6).contains(locInBlue) {
                    continue
                }
            }
            activePencilTouch = touch
            let inBlue = isBluePreviewVisible && bluePreviewContainer.frame.contains(locInZoom)
            onPencilBeganInZoomArea?(touch, locInZoom, inBlue)
            return
        }
        // Absorb all non-stylus touches (e.g. palm resting on palmRestView or empty zoomArea)
        // so taps in the Zoom Area never select objects or leak to the canvas behind.
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activePencilTouch, touches.contains(active) else { return }
        let loc = active.preciseLocation(in: zoomArea)
        onPencilMovedInZoomArea?(active, event, loc)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activePencilTouch, touches.contains(active) else { return }
        let loc = active.preciseLocation(in: zoomArea)
        activePencilTouch = nil
        onPencilEndedInZoomArea?(active, loc)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activePencilTouch, touches.contains(active) else { return }
        activePencilTouch = nil
        onPencilCancelledInZoomArea?(active)
    }
}

// MARK: - Zoom View Options Popover (`…` Button on Upper Bar)

final class ZoomMorePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    /// V116 (#7): Resets BOTH return lines (left at the page edge, right at the sheet end).
    var onResetMarginLine: (() -> Void)?
    var onLineHeightChanged: ((CGFloat) -> Void)?
    var onAutoAdvanceToggled: ((Bool) -> Void)?
    /// V116 (#7): "Automatische Zeilenhöhe" (session-only, never persisted).
    var onAutoLineHeightToggled: ((Bool) -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private var lineHeightCM: CGFloat
    private var autoAdvanceEnabled: Bool
    private var autoLineHeightEnabled: Bool
    /// True when the current template supports automatic line height at all.
    private var lineHeightTemplateSupported: Bool

    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)

    private let resetMarginButton = RoundedActionButton(frame: .zero)

    // Persisted line-height slider card (0.1 cm – 5.0 cm)
    private let lineHeightCard = UIView()
    private let lineHeightTitle = UILabel()
    private let lineHeightValue = UILabel()
    private let lineHeightSlider = UISlider()

    // Session-only custom toggles
    private let autoLineHeightRow = UIView()
    private let autoLineHeightTitle = UILabel()
    private let autoLineHeightSwitch = PencilSwitch(frame: .zero)
    private let autoAdvanceRow = UIView()
    private let autoAdvanceTitle = UILabel()
    private let autoAdvanceSwitch = PencilSwitch(frame: .zero)

    init(lineHeightCM: CGFloat = 0.5,
         autoAdvanceEnabled: Bool = true,
         autoLineHeightEnabled: Bool = true,
         lineHeightTemplateSupported: Bool = true) {
        self.lineHeightCM = max(0.1, min(5.0, lineHeightCM))
        self.autoAdvanceEnabled = autoAdvanceEnabled
        self.autoLineHeightEnabled = autoLineHeightEnabled
        self.lineHeightTemplateSupported = lineHeightTemplateSupported
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 340, height: 336)
    }
    required init?(coder: NSCoder) { fatalError("Use init(lineHeightCM:autoAdvanceEnabled:autoLineHeightEnabled:lineHeightTemplateSupported:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        // V116 (#7): Real title header with the shared liquid-glass close button, exactly
        // like every other panel in the app.
        heading.text = "Zoom-Ansicht Einstellungen"
        heading.font = AppTheme.futuraDemi(19)
        heading.textAlignment = .center
        heading.textColor = AppTheme.ink
        view.addSubview(heading)
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(close)

        let symCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        resetMarginButton.setLabel("Rücksprunglinien zurücksetzen")
        resetMarginButton.setLeadingIcon(UIImage(systemName: "arrow.left.to.line", withConfiguration: symCfg),
                                         tintColor: AppTheme.ink)
        resetMarginButton.addTarget(self, action: #selector(resetMarginTapped), for: .touchUpInside)
        view.addSubview(resetMarginButton)

        // Line-height slider card
        lineHeightCard.backgroundColor = AppTheme.modeRest
        lineHeightCard.layer.cornerRadius = 16
        view.addSubview(lineHeightCard)

        lineHeightTitle.text = "Zeilenhöhe (Enter)"
        lineHeightTitle.font = AppTheme.futuraDemi(14)
        lineHeightTitle.textColor = AppTheme.ink
        lineHeightCard.addSubview(lineHeightTitle)

        lineHeightValue.font = AppTheme.futuraDemi(13.5)
        lineHeightValue.textColor = AppTheme.muted
        lineHeightValue.textAlignment = .right
        lineHeightCard.addSubview(lineHeightValue)

        lineHeightSlider.minimumValue = 0.1
        lineHeightSlider.maximumValue = 5.0
        lineHeightSlider.value = Float(lineHeightCM)
        lineHeightSlider.minimumTrackTintColor = AppTheme.penSelection
        lineHeightSlider.addTarget(self, action: #selector(lineHeightChanged), for: .valueChanged)
        lineHeightCard.addSubview(lineHeightSlider)

        // "Automatische Zeilenhöhe" (session-only)
        autoLineHeightRow.backgroundColor = AppTheme.modeRest
        autoLineHeightRow.layer.cornerRadius = 16
        view.addSubview(autoLineHeightRow)
        autoLineHeightTitle.text = "Automatische Zeilenhöhe"
        autoLineHeightTitle.font = AppTheme.futuraDemi(14.5)
        autoLineHeightTitle.textColor = AppTheme.ink
        autoLineHeightTitle.adjustsFontSizeToFitWidth = true
        autoLineHeightTitle.minimumScaleFactor = 0.85
        autoLineHeightRow.addSubview(autoLineHeightTitle)
        autoLineHeightSwitch.isOn = autoLineHeightEnabled && lineHeightTemplateSupported
        autoLineHeightSwitch.isEnabled = lineHeightTemplateSupported
        autoLineHeightSwitch.accessibilityLabel = "Automatische Zeilenhöhe"
        autoLineHeightSwitch.addTarget(self, action: #selector(autoLineHeightChanged), for: .valueChanged)
        autoLineHeightRow.addSubview(autoLineHeightSwitch)
        autoLineHeightRow.alpha = lineHeightTemplateSupported ? 1 : 0.45

        // "Automatischer Vorschub"
        autoAdvanceRow.backgroundColor = AppTheme.modeRest
        autoAdvanceRow.layer.cornerRadius = 16
        view.addSubview(autoAdvanceRow)
        autoAdvanceTitle.text = "Automatischer Vorschub"
        autoAdvanceTitle.font = AppTheme.futuraDemi(14.5)
        autoAdvanceTitle.textColor = AppTheme.ink
        autoAdvanceTitle.adjustsFontSizeToFitWidth = true
        autoAdvanceTitle.minimumScaleFactor = 0.85
        autoAdvanceRow.addSubview(autoAdvanceTitle)
        autoAdvanceSwitch.isOn = autoAdvanceEnabled
        autoAdvanceSwitch.accessibilityLabel = "Automatischer Vorschub"
        autoAdvanceSwitch.addTarget(self, action: #selector(autoAdvanceChanged), for: .valueChanged)
        autoAdvanceRow.addSubview(autoAdvanceSwitch)

        updateLineHeightLabel()
        refreshLineHeightEditability()
    }

    /// V116 (#7): The slider is only locked while a template-owned automatic line height is
    /// actually in effect. On templates WITHOUT automatic spacing (blank, imported, isometric,
    /// hexagonal, music) the switch is disabled, so the manual slider must stay editable.
    private func refreshLineHeightEditability() {
        let editable = !(lineHeightTemplateSupported && autoLineHeightEnabled)
        lineHeightSlider.isEnabled = editable
        lineHeightSlider.alpha = editable ? 1 : 0.42
        lineHeightValue.alpha = editable ? 1 : 0.55
        lineHeightTitle.alpha = editable ? 1 : 0.72
    }

    private func updateLineHeightLabel() {
        let formatted = String(format: "%.1f cm", Double(lineHeightCM)).replacingOccurrences(of: ".", with: ",")
        lineHeightValue.text = formatted
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let inset: CGFloat = 12
        let rowW = max(120, w - inset * 2)
        heading.frame = CGRect(x: 66, y: 14, width: max(60, w - 132), height: 30)
        close.frame = CGRect(x: w - 60, y: 8, width: 48, height: 48)

        resetMarginButton.setRestingFrame(CGRect(x: inset, y: 58, width: rowW, height: 48))

        lineHeightCard.frame = CGRect(x: inset, y: 114, width: rowW, height: 74)
        lineHeightTitle.frame = CGRect(x: 14, y: 10, width: max(60, rowW - 96), height: 20)
        lineHeightValue.frame = CGRect(x: rowW - 82, y: 10, width: 68, height: 20)
        lineHeightSlider.frame = CGRect(x: 14, y: 34, width: max(60, rowW - 28), height: 32)

        autoLineHeightRow.frame = CGRect(x: inset, y: 196, width: rowW, height: 50)
        autoLineHeightTitle.frame = CGRect(x: 14, y: 0, width: max(60, rowW - 86), height: 50)
        autoLineHeightSwitch.frame = CGRect(x: rowW - 70, y: 8, width: 58, height: 34)

        autoAdvanceRow.frame = CGRect(x: inset, y: 254, width: rowW, height: 50)
        autoAdvanceTitle.frame = CGRect(x: 14, y: 0, width: max(60, rowW - 86), height: 50)
        autoAdvanceSwitch.frame = CGRect(x: rowW - 70, y: 8, width: 58, height: 34)
    }

    @objc private func closeTapped() {
        onInteraction?(close, close.wasPressedByPencil)
        onBubbleDismiss?()
    }

    @objc private func resetMarginTapped() {
        onInteraction?(resetMarginButton, resetMarginButton.wasPressedByPencil)
        onResetMarginLine?()
        onBubbleDismiss?()
    }

    @objc private func lineHeightChanged() {
        guard lineHeightSlider.isEnabled else { return }
        let snapped = CGFloat((Double(lineHeightSlider.value) * 10.0).rounded() / 10.0)
        let clamped = max(0.1, min(5.0, snapped))
        guard abs(clamped - lineHeightCM) >= 0.05 else { return }
        lineHeightCM = clamped
        updateLineHeightLabel()
        onLineHeightChanged?(clamped)
    }

    @objc private func autoLineHeightChanged() {
        autoLineHeightEnabled = autoLineHeightSwitch.isOn
        onInteraction?(autoLineHeightSwitch, autoLineHeightSwitch.wasPressedByPencil)
        refreshLineHeightEditability()
        onAutoLineHeightToggled?(autoLineHeightEnabled)
    }

    @objc private func autoAdvanceChanged() {
        autoAdvanceEnabled = autoAdvanceSwitch.isOn
        onInteraction?(autoAdvanceSwitch, autoAdvanceSwitch.wasPressedByPencil)
        onAutoAdvanceToggled?(autoAdvanceEnabled)
    }
}
