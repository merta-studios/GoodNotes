import UIKit
import UIKit.UIGestureRecognizerSubclass

/// V101 (#13): Screen-sticky translucent bluish-gray physical A5 Lineal (Ruler) with live
/// zoom-adapted metric scale (1 mm / 0.5 cm / 1 cm, switching to 5 cm / 1 cm / 0.5 cm when
/// zoomed far out), independent 1-finger move & 2-finger simultaneous rotate+move with 45°
/// snapping, rotation degree dial with upright numbers & rotating red indicators, visible-canvas
/// 0-mark clamping, and exact Apple Pencil edge-guiding + anti-crossing math.

struct RulerGuideSession {
    /// +1 = top edge side (`topNormal`), -1 = bottom edge side (`-topNormal`).
    let side: CGFloat
    /// Signed offset from the ruler centerline to the clamped stroke center on `side`.
    let clampedOffset: CGFloat
    /// True while the stroke is actively snapping along the ruler edge (started near edge or pressed into edge).
    var isSnappedToEdge: Bool
    /// True once Draw & Hold converts the stroke into a held shape (making it immune to the ruler).
    var immune: Bool = false
}

enum RulerEdgeTouchDecision {
    /// Touch started strictly inside the ruler body (not near an edge) -> block stroke creation!
    case blockedInterior
    /// Touch started near a ruler edge -> snap to that edge and guide along it.
    case snappedEdge(point: CGPoint, session: RulerGuideSession)
    /// Touch started outside the ruler on side `+1` or `-1` -> draw freely on that side, never crossing over!
    case freeSide(session: RulerGuideSession)
}

final class RulerOverlayView: UIView {
    /// V102 (#9): Doubled thickness of the translucent ruler bar in screen points (`136 pt`, 2× V101).
    static let rulerThickness: CGFloat = 136.0
    /// Capture zone outside the edge (pt) where starting a Pencil stroke snaps cleanly to the ruler edge.
    static let edgeSnapOutsidePt: CGFloat = 14.0
    /// Tolerance slightly inside the edge (pt) where touching right on the ruler rim still snaps to that edge.
    static let edgeSnapInsidePt: CGFloat = 9.0
    /// Perpendicular distance beyond the edge (pt) at which a snapped stroke detaches smoothly to freehand.
    static let edgeReleasePt: CGFloat = 16.0
    /// Magnetic snap deadzone around every 45° multiple during 2-finger rotation.
    static let snap45ThresholdDeg: CGFloat = 4.2

    /// Position of the `0` mark in host (`NotebookView`) screen coordinates.
    var originInHost: CGPoint = .zero {
        didSet {
            if hypot(originInHost.x - oldValue.x, originInHost.y - oldValue.y) > 0.05 {
                updateRulerLayerTransforms()
            }
        }
    }

    /// Angle in degrees following the user convention: `90°` = horizontal sideways, `0°` = vertical.
    var angleDegrees: CGFloat = 90.0 {
        didSet {
            if abs(angleDegrees - oldValue) > 0.01 {
                updateRulerLayerTransforms()
            }
        }
    }

    /// True while a cache rebuild was skipped because the ruler was hidden or zooming.
    private var stripCacheDirty: Bool = true

    /// True while the host canvas is actively zooming/pinching/gliding so we GPU-scale
    /// the cached ruler strip at 120 FPS instead of rasterizing a ~7200×200 Retina bitmap per frame.
    var deferStripRebuild: Bool = false {
        didSet {
            if oldValue && !deferStripRebuild && stripCacheDirty && !isHidden {
                rebuildStripCacheIfNeeded(force: false)
                updateRulerLayerTransforms()
            }
        }
    }

    override var isHidden: Bool {
        didSet {
            if oldValue && !isHidden && stripCacheDirty {
                rebuildStripCacheIfNeeded(force: false)
                updateRulerLayerTransforms()
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && !isHidden && stripCacheDirty {
            rebuildStripCacheIfNeeded(force: false)
            updateRulerLayerTransforms()
        }
    }

    /// Live physical scale in screen points per centimeter (`pageFrame.width / 14.8` for A5 paper).
    var pointsPerCm: CGFloat = 40.0 {
        didSet {
            if abs(pointsPerCm - oldValue) > 0.05 {
                if isHidden || alpha < 0.01 || window == nil {
                    stripCacheDirty = true
                } else if deferStripRebuild && cachedStripPointsPerCm > 0.5 && stripImageView.image != nil {
                    stripCacheDirty = true
                    updateRulerLayerTransforms()
                } else {
                    rebuildStripCacheIfNeeded(force: false)
                    updateRulerLayerTransforms()
                }
            }
        }
    }

    /// Visible canvas rect in host coordinates (excluding Bar 1/2 & Sidebar) used to keep the `0` mark reachable
    /// and strictly clip the ruler overlay so it never overlaps toolbars or sidebars.
    var visibleCanvasRect: CGRect = .zero {
        didSet {
            if visibleCanvasRect != oldValue {
                updateCanvasClipMask()
            }
        }
    }

    /// True while the user is actively rotating the ruler with 2 fingers (shows the centered degree dial).
    var isRotating: Bool = false {
        didSet {
            guard isRotating != oldValue else { return }
            dialView.isHidden = !isRotating
            if isRotating {
                dialView.angleDegrees = angleDegrees
                dialView.center = originInHost
                dialView.setNeedsDisplay()
            }
        }
    }

    /// Unit vector along the ruler's length (`90°` -> `(1, 0)` horizontal; `0°` -> `(0, -1)` vertical).
    var axisVector: CGPoint {
        let theta = (angleDegrees - 90.0) * .pi / 180.0
        return CGPoint(x: cos(theta), y: sin(theta))
    }

    /// Unit vector perpendicular to the ruler pointing toward its **top** numbered edge (`90°` -> `(0, -1)` up).
    var topNormalVector: CGPoint {
        let u = axisVector
        return CGPoint(x: u.y, y: -u.x)
    }

    /// Returns `(along, perp)` coordinates of `screenPoint` relative to `originInHost`
    /// where `along` runs along `axisVector` and `perp > 0` is toward the top numbered edge.
    func localCoordinates(of screenPoint: CGPoint) -> (along: CGFloat, perp: CGFloat) {
        let dx = screenPoint.x - originInHost.x
        let dy = screenPoint.y - originInHost.y
        let u = axisVector
        let n = topNormalVector
        return (dx * u.x + dy * u.y, dx * n.x + dy * n.y)
    }

    func screenPoint(along: CGFloat, perp: CGFloat) -> CGPoint {
        let u = axisVector
        let n = topNormalVector
        return CGPoint(
            x: originInHost.x + along * u.x + perp * n.x,
            y: originInHost.y + along * u.y + perp * n.y)
    }

    /// Returns whether a finger touch at `screenPoint` hits the translucent ruler bar.
    func containsScreenPoint(_ screenPoint: CGPoint, extraPadding: CGFloat = 8.0) -> Bool {
        guard !isHidden, alpha > 0.05 else { return false }
        let local = localCoordinates(of: screenPoint)
        return abs(local.perp) <= Self.rulerThickness * 0.5 + extraPadding
    }

    /// Spawns centered in `canvasRect` at exactly `90°` horizontal.
    func resetToDefaultSpawn(in canvasRect: CGRect) {
        visibleCanvasRect = canvasRect
        originInHost = CGPoint(x: canvasRect.midX, y: canvasRect.midY)
        angleDegrees = 90.0
        isRotating = false
        rebuildStripCacheIfNeeded(force: true)
        updateRulerLayerTransforms()
    }

    /// Clamps `point` so the `0` mark stays comfortably inside the visible canvas (never behind bars).
    func clampedOrigin(_ point: CGPoint) -> CGPoint {
        guard visibleCanvasRect.width > 40, visibleCanvasRect.height > 40 else { return point }
        let padX = min(26.0, visibleCanvasRect.width * 0.15)
        let padY = min(26.0, visibleCanvasRect.height * 0.15)
        let safe = visibleCanvasRect.insetBy(dx: padX, dy: padY)
        return CGPoint(
            x: max(safe.minX, min(safe.maxX, point.x)),
            y: max(safe.minY, min(safe.maxY, point.y)))
    }

    /// Smoothly slides the `0` mark back inside the visible canvas if rotation pushed it behind bars/edges.
    func slideOriginIntoVisibleCanvasIfNeeded(animated: Bool) {
        let clamped = clampedOrigin(originInHost)
        guard hypot(clamped.x - originInHost.x, clamped.y - originInHost.y) > 0.5 else { return }
        if !animated {
            originInHost = clamped
            return
        }
        let startOrigin = originInHost
        let startTime = CACurrentMediaTime()
        let duration: CFTimeInterval = 0.24
        slideAnimStart = startOrigin
        slideAnimTarget = clamped
        slideAnimStartTime = startTime
        slideAnimDuration = duration
        slideLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(stepSlideOriginAnimation))
        link.add(to: .main, forMode: .common)
        slideLink = link
    }

    private var slideLink: CADisplayLink?
    private var slideAnimStart: CGPoint = .zero
    private var slideAnimTarget: CGPoint = .zero
    private var slideAnimStartTime: CFTimeInterval = 0
    private var slideAnimDuration: CFTimeInterval = 0.24

    func cancelSlideAnimation() {
        slideLink?.invalidate()
        slideLink = nil
    }

    @objc private func stepSlideOriginAnimation() {
        let elapsed = CACurrentMediaTime() - slideAnimStartTime
        let t = max(0.0, min(1.0, elapsed / slideAnimDuration))
        let eased = CGFloat(1.0 - pow(1.0 - t, 3.0))
        originInHost = CGPoint(
            x: slideAnimStart.x + (slideAnimTarget.x - slideAnimStart.x) * eased,
            y: slideAnimStart.y + (slideAnimTarget.y - slideAnimStart.y) * eased)
        if t >= 1.0 {
            originInHost = slideAnimTarget
            cancelSlideAnimation()
        }
    }

    // MARK: - Apple Pencil Drawing & Erasing Edge Constraint Engine

    /// Evaluates touch-down for an affected tool (`Hauptstift`, `Textmarker`, `Bleistift`, `Tape`, `Radierer`).
    /// - `halfToolRadiusPt`: half of the tool's painted stroke width (or eraser radius) in screen points so
    ///   even thick highlighters, tape, and erasers sit cleanly flush against the edge without bleeding over it!
    func evaluateStrokeStart(at screenPoint: CGPoint,
                             halfToolRadiusPt: CGFloat) -> RulerEdgeTouchDecision {
        let halfRuler = Self.rulerThickness * 0.5
        let local = localCoordinates(of: screenPoint)
        let absPerp = abs(local.perp)
        let side: CGFloat = local.perp >= 0 ? 1.0 : -1.0
        let edgeOffset = halfRuler + max(0.5, halfToolRadiusPt)

        // Strictly inside the ruler interior (not close to either edge) -> blocked!
        if absPerp < halfRuler - Self.edgeSnapInsidePt {
            return .blockedInterior
        }
        // Near an edge (either slightly on the rim or within snap capture distance outside) -> snap to edge!
        if absPerp <= halfRuler + max(Self.edgeSnapOutsidePt, halfToolRadiusPt + 8.0) {
            let snapped = self.screenPoint(along: local.along, perp: side * edgeOffset)
            let session = RulerGuideSession(side: side,
                                            clampedOffset: edgeOffset,
                                            isSnappedToEdge: true)
            return .snappedEdge(point: snapped, session: session)
        }
        // Outside on side `+1` or `-1` -> freehand, but locked to `side` so it can NEVER cross the ruler!
        let session = RulerGuideSession(side: side,
                                        clampedOffset: edgeOffset,
                                        isSnappedToEdge: false)
        return .freeSide(session: session)
    }

    /// Projects a subsequent sample during an active stroke or erase drag so:
    /// - Edge-snapped strokes glide straight along the ruler edge (detaching cleanly if pulled away).
    /// - Freehand strokes (and erasers) hitting the ruler slide along the edge and NEVER cross over!
    func constrainStrokePoint(_ screenPoint: CGPoint, session: inout RulerGuideSession) -> CGPoint {
        guard !session.immune else { return screenPoint }
        let local = localCoordinates(of: screenPoint)
        let signedDist = local.perp * session.side

        if session.isSnappedToEdge {
            // Pull clearly away from the edge -> detach smoothly to freehand on `session.side`.
            if signedDist > session.clampedOffset + Self.edgeReleasePt {
                session.isSnappedToEdge = false
                return screenPoint
            }
            // Otherwise stay razor-straight along the ruler edge!
            return self.screenPoint(along: local.along, perp: session.side * session.clampedOffset)
        } else {
            // Prevent ANY stroke or eraser from entering or crossing to the other side of the ruler.
            if signedDist <= session.clampedOffset {
                return self.screenPoint(along: local.along, perp: session.side * session.clampedOffset)
            }
            return screenPoint
        }
    }

    // MARK: - Init & GPU-Cached Rendering

    private let stripImageView = UIImageView()
    private let dialView = RulerDialOverlayView(frame: CGRect(x: 0, y: 0, width: 76, height: 76))
    private let canvasMaskLayer = CAShapeLayer()
    private var cachedStripPointsPerCm: CGFloat = -1
    private var cachedStripHalfLength: CGFloat = 0
    private var cachedStripDarkStyle: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        isUserInteractionEnabled = false // Touches route through NotebookView + RulerGestureRecognizer!

        stripImageView.isUserInteractionEnabled = false
        stripImageView.contentMode = .scaleToFill
        stripImageView.layer.allowsEdgeAntialiasing = true
        addSubview(stripImageView)

        dialView.isHidden = true
        dialView.isUserInteractionEnabled = false
        addSubview(dialView)

        layer.mask = canvasMaskLayer

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in
            view.rebuildStripCacheIfNeeded(force: true)
            if view.isRotating { view.dialView.setNeedsDisplay() }
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        cancelSlideAnimation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateCanvasClipMask()
        rebuildStripCacheIfNeeded(force: false)
        updateRulerLayerTransforms()
    }

    private func updateCanvasClipMask() {
        let clipRect: CGRect
        if visibleCanvasRect.width > 1 && visibleCanvasRect.height > 1 {
            clipRect = visibleCanvasRect.intersection(bounds)
        } else {
            clipRect = bounds
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvasMaskLayer.frame = bounds
        canvasMaskLayer.path = UIBezierPath(rect: clipRect.isNull ? .zero : clipRect).cgPath
        CATransaction.commit()
    }

    private func updateRulerLayerTransforms() {
        let theta = (angleDegrees - 90.0) * .pi / 180.0
        var transform = CGAffineTransform(rotationAngle: theta)
        if deferStripRebuild && cachedStripPointsPerCm > 0.5 {
            let liveScaleX = max(0.2, min(5.0, max(4.0, pointsPerCm) / cachedStripPointsPerCm))
            if abs(liveScaleX - 1.0) > 0.001 {
                transform = transform.scaledBy(x: liveScaleX, y: 1.0)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stripImageView.center = originInHost
        stripImageView.transform = transform
        if isRotating {
            dialView.center = originInHost
            dialView.angleDegrees = angleDegrees
            dialView.setNeedsDisplay()
        }
        CATransaction.commit()
    }

    private func rebuildStripCacheIfNeeded(force: Bool) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        if !force && (isHidden || alpha < 0.01 || window == nil) {
            stripCacheDirty = true
            return
        }
        let halfLen = max(1400, ceil(hypot(bounds.width, bounds.height) + 260))
        let dark = traitCollection.userInterfaceStyle == .dark
        let ptPerCm = max(4.0, pointsPerCm)
        if !force,
           cachedStripDarkStyle == dark,
           abs(cachedStripHalfLength - halfLen) < 24,
           abs(cachedStripPointsPerCm - ptPerCm) <= 0.15 {
            stripCacheDirty = false
            return
        }
        stripCacheDirty = false
        cachedStripDarkStyle = dark
        cachedStripHalfLength = halfLen
        cachedStripPointsPerCm = ptPerCm

        let shadowPadY: CGFloat = 14
        let stripW = halfLen * 2
        let stripH = Self.rulerThickness + shadowPadY * 2
        let centerY = stripH * 0.5
        let halfH = Self.rulerThickness * 0.5

        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = window?.screen.scale ?? traitCollection.displayScale
        if format.scale <= 0 { format.scale = 2.0 }

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: stripW, height: stripH), format: format)
        let image = renderer.image { rendererCtx in
            let ctx = rendererCtx.cgContext
            ctx.translateBy(x: halfLen, y: centerY)

            let barRect = CGRect(x: -halfLen, y: -halfH, width: stripW, height: Self.rulerThickness)

            // 1. Soft translucent bluish-gray infinite ruler body with subtle elevation shadow.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 10,
                          color: UIColor.black.withAlphaComponent(dark ? 0.34 : 0.16).cgColor)
            let bodyColor = dark
                ? UIColor(red: 0.42, green: 0.49, blue: 0.57, alpha: 0.62)
                : UIColor(red: 0.72, green: 0.79, blue: 0.86, alpha: 0.62)
            ctx.setFillColor(bodyColor.cgColor)
            ctx.fill(barRect)
            ctx.restoreGState()

            // Subtle glass sheen gradient across the ruler width for tactile depth.
            let gradColors = [
                UIColor.white.withAlphaComponent(dark ? 0.10 : 0.22).cgColor,
                UIColor.clear.cgColor,
                UIColor(red: 0.20, green: 0.28, blue: 0.38, alpha: dark ? 0.16 : 0.08).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: gradColors,
                                     locations: [0.0, 0.5, 1.0]) {
                ctx.saveGState()
                ctx.clip(to: barRect)
                ctx.drawLinearGradient(grad,
                                       start: CGPoint(x: 0, y: -halfH),
                                       end: CGPoint(x: 0, y: halfH),
                                       options: [])
                ctx.restoreGState()
            }

            // Crisp translucent top & bottom edge borders.
            let edgeBorderColor = dark
                ? UIColor(red: 0.74, green: 0.82, blue: 0.90, alpha: 0.48)
                : UIColor(red: 0.36, green: 0.45, blue: 0.54, alpha: 0.44)
            ctx.setStrokeColor(edgeBorderColor.cgColor)
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: -halfLen, y: -halfH + 0.5))
            ctx.addLine(to: CGPoint(x: halfLen, y: -halfH + 0.5))
            ctx.move(to: CGPoint(x: -halfLen, y: halfH - 0.5))
            ctx.addLine(to: CGPoint(x: halfLen, y: halfH - 0.5))
            ctx.strokePath()

            // 2. Metric tick marks along the full pre-rendered strip.
            let zoomedFarOut = ptPerCm < 28.0
            let tickColorMajor = UIColor.black.withAlphaComponent(dark ? 0.58 : 0.46)
            let tickColorMinor = UIColor.black.withAlphaComponent(dark ? 0.42 : 0.32)
            let numberFont = AppTheme.futuraDemi(11.5)
            let numberAttrs: [NSAttributedString.Key: Any] = [
                .font: numberFont,
                .foregroundColor: UIColor.black
            ]
            let topEdgeY = -halfH
            let bottomEdgeY = halfH
            let minAlong = -halfLen + 16
            let maxAlong = halfLen - 16

            if !zoomedFarOut {
                let ptPerMm = ptPerCm / 10.0
                let startMm = Int(floor(minAlong / ptPerMm))
                let endMm = Int(ceil(maxAlong / ptPerMm))
                for mm in startMm...endMm {
                    let x = CGFloat(mm) * ptPerMm
                    let absMm = abs(mm)
                    let isCm = (absMm % 10 == 0)
                    let isHalfCm = !isCm && (absMm % 5 == 0)
                    let tickLen: CGFloat
                    let lineW: CGFloat
                    if isCm {
                        tickLen = 15.0
                        lineW = 1.3
                        ctx.setStrokeColor(tickColorMajor.cgColor)
                    } else if isHalfCm {
                        tickLen = 10.5
                        lineW = 1.05
                        ctx.setStrokeColor(tickColorMinor.cgColor)
                    } else {
                        tickLen = 6.5
                        lineW = 0.85
                        ctx.setStrokeColor(tickColorMinor.cgColor)
                    }
                    ctx.setLineWidth(lineW)
                    ctx.move(to: CGPoint(x: x, y: topEdgeY))
                    ctx.addLine(to: CGPoint(x: x, y: topEdgeY + tickLen))
                    ctx.move(to: CGPoint(x: x, y: bottomEdgeY))
                    ctx.addLine(to: CGPoint(x: x, y: bottomEdgeY - tickLen))
                    ctx.strokePath()

                    if isCm {
                        let cmVal = absMm / 10
                        let str = "\(cmVal)" as NSString
                        let sz = str.size(withAttributes: numberAttrs)
                        str.draw(at: CGPoint(x: x - sz.width * 0.5, y: topEdgeY + tickLen + 2.0),
                                 withAttributes: numberAttrs)
                    }
                }
            } else {
                let ptPerHalfCm = ptPerCm * 0.5
                let showHalfCm = ptPerHalfCm >= 3.2
                let startHalf = Int(floor(minAlong / ptPerHalfCm))
                let endHalf = Int(ceil(maxAlong / ptPerHalfCm))
                for h in startHalf...endHalf {
                    let absH = abs(h)
                    let isFiveCm = (absH % 10 == 0)
                    let isOneCm = !isFiveCm && (absH % 2 == 0)
                    if !isFiveCm && !isOneCm && !showHalfCm { continue }
                    let x = CGFloat(h) * ptPerHalfCm
                    let tickLen: CGFloat
                    let lineW: CGFloat
                    if isFiveCm {
                        tickLen = 15.0
                        lineW = 1.35
                        ctx.setStrokeColor(tickColorMajor.cgColor)
                    } else if isOneCm {
                        tickLen = 10.5
                        lineW = 1.0
                        ctx.setStrokeColor(tickColorMinor.cgColor)
                    } else {
                        tickLen = 6.0
                        lineW = 0.8
                        ctx.setStrokeColor(tickColorMinor.cgColor)
                    }
                    ctx.setLineWidth(lineW)
                    ctx.move(to: CGPoint(x: x, y: topEdgeY))
                    ctx.addLine(to: CGPoint(x: x, y: topEdgeY + tickLen))
                    ctx.move(to: CGPoint(x: x, y: bottomEdgeY))
                    ctx.addLine(to: CGPoint(x: x, y: bottomEdgeY - tickLen))
                    ctx.strokePath()

                    if isFiveCm {
                        let cmVal = absH / 2
                        let str = "\(cmVal)" as NSString
                        let sz = str.size(withAttributes: numberAttrs)
                        str.draw(at: CGPoint(x: x - sz.width * 0.5, y: topEdgeY + tickLen + 2.0),
                                 withAttributes: numberAttrs)
                    }
                }
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let savedTransform = stripImageView.transform
        stripImageView.transform = .identity
        stripImageView.bounds = CGRect(x: 0, y: 0, width: stripW, height: stripH)
        stripImageView.image = image
        stripImageView.center = originInHost
        stripImageView.transform = savedTransform
        CATransaction.commit()
    }
}

private final class RulerDialOverlayView: UIView {
    var angleDegrees: CGFloat = 90.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let theta = (angleDegrees - 90.0) * .pi / 180.0
        let radius: CGFloat = 29.0
        ctx.saveGState()

        let circleRect = CGRect(x: center.x - radius, y: center.y - radius,
                                width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 7,
                      color: UIColor.black.withAlphaComponent(0.20).cgColor)
        ctx.setFillColor((dark
            ? UIColor(white: 0.18, alpha: 0.92)
            : UIColor(white: 0.98, alpha: 0.93)).cgColor)
        ctx.fillEllipse(in: circleRect)
        ctx.restoreGState()

        ctx.setStrokeColor((dark
            ? UIColor.white.withAlphaComponent(0.28)
            : UIColor.black.withAlphaComponent(0.18)).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: circleRect)

        for deg in stride(from: 0, to: 360, by: 15) {
            let rad = CGFloat(deg) * .pi / 180.0
            let is45 = (deg % 45 == 0)
            let outerR = radius - 1.5
            let innerR = outerR - (is45 ? 6.5 : 3.2)
            ctx.setStrokeColor((is45
                ? (dark ? UIColor.white.withAlphaComponent(0.85) : UIColor.black.withAlphaComponent(0.75))
                : (dark ? UIColor.white.withAlphaComponent(0.32) : UIColor.black.withAlphaComponent(0.26))).cgColor)
            ctx.setLineWidth(is45 ? 1.8 : 0.9)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: center.x + innerR * cos(rad), y: center.y + innerR * sin(rad)))
            ctx.addLine(to: CGPoint(x: center.x + outerR * cos(rad), y: center.y + outerR * sin(rad)))
            ctx.strokePath()
        }

        ctx.setStrokeColor(UIColor.systemRed.cgColor)
        ctx.setLineWidth(2.4)
        ctx.setLineCap(.round)
        for sign: CGFloat in [-1, 1] {
            let a = theta + (sign < 0 ? .pi : 0)
            let rIn = radius - 8.5
            let rOut = radius + 2.5
            ctx.move(to: CGPoint(x: center.x + rIn * cos(a), y: center.y + rIn * sin(a)))
            ctx.addLine(to: CGPoint(x: center.x + rOut * cos(a), y: center.y + rOut * sin(a)))
            ctx.strokePath()
        }

        let rawMod = ((Int(angleDegrees.rounded()) % 180) + 180) % 180
        let text = "\(rawMod)°" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: AppTheme.futuraDemi(14.5),
            .foregroundColor: dark ? UIColor.white : UIColor.black
        ]
        let sz = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: center.x - sz.width * 0.5, y: center.y - sz.height * 0.5),
                  withAttributes: attrs)

        ctx.restoreGState()
    }
}

/// Custom direct-finger-only gesture recognizer that handles BOTH 1-finger drag AND
/// 2-finger simultaneous rotate + translate exclusively when touching the Lineal,
/// completely ignoring Apple Pencil and touches outside the ruler!
final class RulerGestureRecognizer: UIGestureRecognizer {
    weak var rulerView: RulerOverlayView?
    var shouldAllowStart: (() -> Bool)?
    /// V105 (#1): Ignore touches that land on any foreground UI bar/popover (Bar 1/2/3,
    /// History, Timer, Lasso Bar, Sidebar, Popovers) even when the Ruler extends behind them!
    var shouldIgnoreTouchAtPoint: ((CGPoint) -> Bool)?
    var onSnapFeedback: (() -> Void)?

    private var trackedTouches: [UITouch] = []
    private var lastCentroid: CGPoint = .zero
    private var lastTwoFingerAngle: CGFloat = 0
    private var unsnappedAngleDeg: CGFloat = 90.0
    private var lastSnapped45Multiple: Int? = 2 // 90° = 2 * 45°

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        cancelsTouchesInView = true
        delaysTouchesBegan = false
    }

    override func reset() {
        super.reset()
        trackedTouches.removeAll()
        if let ruler = rulerView, ruler.isRotating {
            ruler.isRotating = false
            ruler.slideOriginIntoVisibleCanvasIfNeeded(animated: true)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view, let ruler = rulerView, !ruler.isHidden, ruler.alpha > 0.05 else {
            state = .failed
            return
        }
        if let allow = shouldAllowStart, !allow() {
            state = .failed
            return
        }

        let directTouches = touches.filter { $0.type == .direct }
        guard !directTouches.isEmpty else {
            if trackedTouches.isEmpty { state = .failed }
            return
        }

        for touch in directTouches {
            guard trackedTouches.count < 2 else { continue }
            let loc = touch.location(in: view)
            // V105 (#1): Never hijack taps on foreground toolbars/bars/buttons sitting over the ruler!
            if shouldIgnoreTouchAtPoint?(loc) == true { continue }
            // First finger MUST land directly on the ruler; a second finger joining an already
            // claimed 1-finger ruler touch (or landing near the ruler) smoothly initiates rotation!
            let hitsRuler = ruler.containsScreenPoint(loc, extraPadding: trackedTouches.isEmpty ? 10.0 : 48.0)
            if hitsRuler {
                trackedTouches.append(touch)
            }
        }

        guard !trackedTouches.isEmpty else {
            state = .failed
            return
        }

        ruler.cancelSlideAnimation()
        syncAnchors(in: view)
        if state == .possible {
            state = .began
        } else {
            state = .changed
        }
        updateRotatingFlag(ruler: ruler)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view, let ruler = rulerView, !trackedTouches.isEmpty else { return }

        if trackedTouches.count == 1 {
            let cur = trackedTouches[0].location(in: view)
            let dx = cur.x - lastCentroid.x
            let dy = cur.y - lastCentroid.y
            lastCentroid = cur
            ruler.originInHost = ruler.clampedOrigin(CGPoint(
                x: ruler.originInHost.x + dx,
                y: ruler.originInHost.y + dy))
            state = .changed
        } else if trackedTouches.count >= 2 {
            let p0 = trackedTouches[0].location(in: view)
            let p1 = trackedTouches[1].location(in: view)
            let centroid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
            let angle = atan2(p1.y - p0.y, p1.x - p0.x)
            let dAngleRad = atan2(sin(angle - lastTwoFingerAngle), cos(angle - lastTwoFingerAngle))
            let dAngleDeg = dAngleRad * 180.0 / .pi

            let prevAngleDeg = ruler.angleDegrees
            unsnappedAngleDeg += dAngleDeg

            // Snap cleanly every 45° with gentle magnetic deadzone + haptic tick on snap entry!
            let nearestMult = Int((unsnappedAngleDeg / 45.0).rounded())
            let nearest45 = CGFloat(nearestMult) * 45.0
            let nextAngleDeg: CGFloat
            if abs(unsnappedAngleDeg - nearest45) <= RulerOverlayView.snap45ThresholdDeg {
                nextAngleDeg = nearest45
                if lastSnapped45Multiple != nearestMult {
                    lastSnapped45Multiple = nearestMult
                    onSnapFeedback?()
                }
            } else {
                nextAngleDeg = unsnappedAngleDeg
                lastSnapped45Multiple = nil
            }

            // Pivot the ruler's `0` mark around the previous finger centroid by the actual
            // applied delta rotation, PLUS translate by finger centroid delta!
            let appliedRad = (nextAngleDeg - prevAngleDeg) * .pi / 180.0
            let relX = ruler.originInHost.x - lastCentroid.x
            let relY = ruler.originInHost.y - lastCentroid.y
            let cosA = cos(appliedRad), sinA = sin(appliedRad)
            let rotX = relX * cosA - relY * sinA
            let rotY = relX * sinA + relY * cosA

            ruler.angleDegrees = nextAngleDeg
            ruler.originInHost = CGPoint(x: centroid.x + rotX, y: centroid.y + rotY)

            lastCentroid = centroid
            lastTwoFingerAngle = angle
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        handleTouchEndOrCancel(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        handleTouchEndOrCancel(touches, cancelled: true)
    }

    private func handleTouchEndOrCancel(_ touches: Set<UITouch>, cancelled: Bool) {
        trackedTouches.removeAll { touches.contains($0) }
        guard let view, let ruler = rulerView else {
            state = cancelled ? .cancelled : .ended
            return
        }
        if trackedTouches.isEmpty {
            let wasRotating = ruler.isRotating
            ruler.isRotating = false
            if wasRotating {
                ruler.slideOriginIntoVisibleCanvasIfNeeded(animated: true)
            } else {
                ruler.originInHost = ruler.clampedOrigin(ruler.originInHost)
            }
            state = cancelled ? .cancelled : .ended
        } else {
            // Dropped from 2 fingers to 1 finger: stop rotation dial and slide 0-mark inside if needed.
            let wasRotating = ruler.isRotating
            ruler.isRotating = false
            if wasRotating {
                ruler.slideOriginIntoVisibleCanvasIfNeeded(animated: true)
            }
            syncAnchors(in: view)
            state = .changed
        }
    }

    private func syncAnchors(in view: UIView) {
        if trackedTouches.count == 1 {
            lastCentroid = trackedTouches[0].location(in: view)
        } else if trackedTouches.count >= 2 {
            let p0 = trackedTouches[0].location(in: view)
            let p1 = trackedTouches[1].location(in: view)
            lastCentroid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
            lastTwoFingerAngle = atan2(p1.y - p0.y, p1.x - p0.x)
            if let ruler = rulerView {
                unsnappedAngleDeg = ruler.angleDegrees
                let mult = Int((unsnappedAngleDeg / 45.0).rounded())
                lastSnapped45Multiple = abs(unsnappedAngleDeg - CGFloat(mult) * 45.0) <= RulerOverlayView.snap45ThresholdDeg ? mult : nil
            }
        }
    }

    private func updateRotatingFlag(ruler: RulerOverlayView) {
        ruler.isRotating = trackedTouches.count >= 2
    }
}
