import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

final class TouchBlockingBarView: UIView {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

final class HistoryBarView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -8).contains(point)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, self.point(inside: point, with: event) else { return nil }
        if let hit = super.hitTest(point, with: event), hit !== self { return hit }
        // Route taps near the outer margins of the compact history pill directly
        // to Undo (left half) or Redo (right half) while collapsed.
        let buttons = subviews.compactMap { $0 as? HistoryButton }.filter { !$0.isHidden }
        if let closest = buttons.min(by: {
            abs(point.x - $0.frame.midX) < abs(point.x - $1.frame.midX)
        }) {
            return closest
        }
        return self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

final class HistoryButton: UIButton {
    private let glyph = UIImageView()
    func setArtwork(_ image: UIImage?) {
        glyph.image = image?.withRenderingMode(.alwaysOriginal)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        if glyph.superview == nil { addSubview(glyph) }
        glyph.alpha = showsUnavailable ? 0.42 : 1
    }
    var wasPressedByPencil = false
    var showsUnavailable = false { didSet {
        if showsUnavailable != oldValue { updateAppearance() }
    } }
    var isScrubbing = false { didSet { updateAppearance() } }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    var isPencilHovered = false { didSet {
        if isPencilHovered != oldValue { updateAppearance() }
    } }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue { updateAppearance() }
    } }

    override var isEnabled: Bool { didSet {
        if isEnabled != oldValue { updateAppearance() }
    } }

    func updateAppearance() {
        let color: UIColor = isScrubbing ? AppTheme.modeRest :
            isHighlighted ? AppTheme.pressed :
            isPencilHovered && isEnabled ? AppTheme.hover : .clear
        // A disabled icon is NEUTRAL GRAY, without a green fill or glow.
        // While drawing, showsUnavailable is frozen by updateHistoryButtons().
        glyph.alpha = showsUnavailable ? 0.42 : 1
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backgroundColor = color
            self.transform = self.isHighlighted
                ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        }
        layer.cornerRadius = 11
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: (bounds.width - 28) / 2,
                             y: (bounds.height - 28) / 2, width: 28, height: 28)
        layer.shadowPath = UIBezierPath(roundedRect: bounds,
            cornerRadius: 11).cgPath
    }
}

// The translucent gray frame is a SIBLING behind the selection tile. A
// selected button therefore remains white on hover; gray appears around it.
final class ToolButton: UIButton {
    private let glyph = UIImageView()
    var artworkImage: UIImage? { glyph.image }
    var iconTrailingSpace: CGFloat = 0 { didSet { setNeedsLayout() } }
    func setArtwork(_ image: UIImage?) {
        glyph.image = image?.withRenderingMode(.alwaysOriginal)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        if glyph.superview == nil { addSubview(glyph) }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let available = max(0, bounds.width - iconTrailingSpace)
        glyph.frame = CGRect(x: (available - 29) / 2,
                             y: (bounds.height - 29) / 2, width: 29, height: 29)
    }
    weak var hoverFrame: UIView?
    var onPressedChange: (() -> Void)?
    var wasPressedByPencil = false
    var isSelectedTool = false { didSet {
        if isSelectedTool != oldValue { updateAppearance() }
    } }
    var isPencilHovered = false { didSet {
        if isPencilHovered != oldValue { updateAppearance() }
    } }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue { updateAppearance() }
    } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    private func updateAppearance() {
        let pressed = isHighlighted
        let visible = pressed || isPencilHovered
        let scale = pressed ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = scale
            self.hoverFrame?.transform = scale
            self.hoverFrame?.alpha = visible && !self.isSelectedTool ? 1 : 0
        }
        onPressedChange?()
    }
}

// One vector preview for both tools; radius/ink width come from the SAME
// constants as rendering and erasing, then scale with the page, not the screen.
final class Bar2OverflowChevronButton: UIButton {
    var wasPressedByPencil = false
    private var isHovering = false
    private let chevronView = UIImageView()

    init(kindLabel: String) {
        super.init(frame: .zero)
        accessibilityLabel = kindLabel + " öffnen"
        backgroundColor = UIColor.black.withAlphaComponent(0.32)
        layer.cornerCurve = .continuous

        let cfg = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .bold)
        chevronView.image = UIImage(systemName: "chevron.down", withConfiguration: cfg)
        chevronView.tintColor = .white
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        addSubview(chevronView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(kindLabel:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) * 0.5
        let iconSize: CGFloat = 14
        chevronView.frame = CGRect(
            x: (bounds.width - iconSize) * 0.5,
            y: (bounds.height - iconSize) * 0.5 + 0.5,
            width: iconSize,
            height: iconSize)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
        updateVisual(animated: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        updateVisual(animated: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        updateVisual(animated: true)
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = gesture.state == .began || gesture.state == .changed
        guard hovered != isHovering else { return }
        isHovering = hovered
        updateVisual(animated: true)
    }

    private func updateVisual(animated: Bool) {
        let active = isHighlighted || isHovering
        let targetBg = UIColor.black.withAlphaComponent(isHighlighted ? 0.56 : (isHovering ? 0.46 : 0.32))
        let targetScale: CGFloat = isHighlighted ? 1.15 : (isHovering ? 1.10 : 1.0)
        let apply = {
            self.backgroundColor = targetBg
            self.transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
            self.chevronView.alpha = active ? 1.0 : 0.92
        }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }
}

/// Finger pan/pinch is handled entirely by UIKit's UIScrollView. Pencil and
/// explicit modal interactions pass straight through to NotebookView.
final class FingerCanvasScrollView: UIScrollView {
    var shouldPassThroughAllTouches = false
    var shouldBlockFingerNavigation = false
    var allowsPencilScrolling = false
    var shouldClaimDirectTouchAtPoint: ((CGPoint) -> Bool)?
    var shouldTreatDirectTouchAsStylus: ((UITouch, UIEvent?) -> Bool)?
    var shouldIgnorePalmTouch: ((UITouch, UIEvent?) -> Bool)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        panGestureRecognizer.isEnabled = false
        pinchGestureRecognizer?.isEnabled = false
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer ||
           gestureRecognizer === pinchGestureRecognizer {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if shouldPassThroughAllTouches || shouldBlockFingerNavigation { return nil }
        if !allowsPencilScrolling, let touches = event?.allTouches,
           touches.contains(where: {
               $0.type == .pencil ||
               (shouldTreatDirectTouchAsStylus?($0, event) ?? false) ||
               (shouldIgnorePalmTouch?($0, event) ?? false)
           }) { return nil }
        // V91 (#40): Never swallow a 2-finger pinch inside a Lasso selection —
        // let UIScrollView handle native 2-finger zoom directly!
        let activeDirectCount = event?.allTouches?.filter {
            $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled &&
            !(shouldIgnorePalmTouch?($0, event) ?? false)
        }.count ?? 0
        if activeDirectCount < 2,
           let shouldClaim = shouldClaimDirectTouchAtPoint, shouldClaim(point) { return nil }
        return super.hitTest(point, with: event)
    }

    /// `hitTest` cannot always see the touch that is currently being routed.
    /// Forwarding Pencil / capacitive-stylus touches explicitly guarantees that writing
    /// never dies just because this transparent navigation layer owns the finger gestures.
    private func splitTouches(_ touches: Set<UITouch>, event: UIEvent?) -> (stylus: Set<UITouch>, fingers: Set<UITouch>) {
        var stylus: Set<UITouch> = []
        var fingers: Set<UITouch> = []
        for t in touches {
            if t.type == .pencil || (!allowsPencilScrolling && (shouldTreatDirectTouchAsStylus?(t, event) ?? false)) {
                stylus.insert(t)
            } else if shouldIgnorePalmTouch?(t, event) ?? false {
                // Drop resting palm contacts completely so they never pan/zoom.
                continue
            } else {
                fingers.insert(t)
            }
        }
        return (stylus, fingers)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesBegan(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesBegan(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesBegan(parts.fingers, with: event) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesMoved(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesMoved(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesMoved(parts.fingers, with: event) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesEnded(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesEnded(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesEnded(parts.fingers, with: event) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesCancelled(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesCancelled(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesCancelled(parts.fingers, with: event) }
    }
}

final class ToolPreviewOverlay: UIView {
    var location: CGPoint = .zero
    var paper: CGRect = .zero
    var fullPage: CGRect = .zero
    var pencilAltitude: CGFloat = .pi / 2
    var pencilAzimuth: CGFloat = 0
    var pencilPressureEnabled = true
    var pencilTiltEnabled = true
    var grainSeed: UInt64 = 0
    var grainZoom: CGFloat = 1
    var tool: DrawingTool = .fineliner
    var renderQuality = RenderQualitySettings.default
    var inkDiameter: CGFloat = 1.8
    var markerRectangular = false
    var fountainNib = false
    var brushNib = false
    var brushPressure = 2
    var brushForce: CGFloat = 0
    var fountainRounding = 0
    var fountainPressure = 2
    var fountainForce: CGFloat = 0
    var fountainSharpness = 50
    var fountainRoll: CGFloat = 0
    var nibRoll: CGFloat = 0
    var inkColor: UIColor = UIColor(red: 0.13, green: 0.17, blue: 0.15, alpha: 1)
    var eraserDiameter: CGFloat = 20
    var eraserNoteClip: CGRect?
    var eraserOcclusions: [CGRect] = []
    var eraserOverdrawTables: [InkStroke] = []
    var isTouching = false

    override func draw(_ rect: CGRect) {
        guard !paper.isNull, paper.contains(location),
              let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        ctx.clip(to: paper)
        if tool == .eraser {
            if let eraserNoteClip { ctx.clip(to: eraserNoteClip) }
            else if !eraserOcclusions.isEmpty {
                let visible = UIBezierPath(rect: paper)
                for note in eraserOcclusions { visible.append(UIBezierPath(rect: note)) }
                visible.usesEvenOddFillRule = true
                ctx.addPath(visible.cgPath)
                ctx.clip(using: .evenOdd)
            }
        }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        switch tool {
        case .lasso: return
        case .fineliner, .highlighter, .pencil, .tape, .drawShape:
            if tool == .pencil {
                // V116 (#4): The hover dab must look like the real line. It now uses the
                // same mid force used for a normal press AND the same page-locked grain
                // tiling (`pageFrame`) as committed ink, so particle size, phase and
                // density match instead of showing an unrelated sparse stamp.
                ctx.setFillColor(inkColor.cgColor)
                PencilGrain.draw(in: ctx, at: location, diameter: inkDiameter,
                    altitude: pencilAltitude,
                    azimuth: pencilTiltEnabled ? pencilAzimuth : 0,
                    force: pencilPressureEnabled ? 0.48 : 0.60,
                    seed: grainSeed, particleScale: grainZoom,
                    densityScale: CGFloat(renderQuality.pencilGrainScale),
                    pressureEnabled: pencilPressureEnabled,
                    tiltEnabled: pencilTiltEnabled,
                    pageFrame: fullPage.width > 1 ? fullPage : nil)
                break
            }
            ctx.setFillColor(inkColor.withAlphaComponent(tool == .highlighter ? 0.5 : 0.9).cgColor)
            if tool == .tape {
                ctx.addPath(TapeNib.sweptPath(points: [location],
                                              height: max(8, inkDiameter), rolls: [nibRoll]))
                ctx.fillPath()
            } else if fountainNib {
                let hoverRefScale = fullPage.width > 1 ? (720.0 / fullPage.width) : 1.0
                let nib = FountainNib.sweptPath(points: [location],
                    forces: [fountainForce], rolls: [fountainRoll],
                    baseWidth: inkDiameter, pressure: fountainPressure,
                    rounding: fountainRounding, sharpness: fountainSharpness,
                    rotates: true, taperStart: false, taperEnd: false,
                    referenceScale: hoverRefScale)
                ctx.addPath(nib)
                ctx.fillPath()
            } else if markerRectangular {
                ctx.addPath(MarkerNib.sweptPath(points: [location],
                                                 inkWidth: inkDiameter, rolls: [nibRoll]))
                ctx.fillPath()
            } else {
                // Brush hover must show the same pressure-shaped stamp as the
                // first painted sample, not the unscaled base width.
                let hoverRefScale = fullPage.width > 1 ? (720.0 / fullPage.width) : 1.0
                let diameter = brushNib ? max(0.7, inkDiameter *
                    BrushNib.widthFactor(pressure: brushForce,
                                         sensitivity: brushPressure,
                                         baseWidthRef: inkDiameter * hoverRefScale)) : inkDiameter
                ctx.fillEllipse(in: CGRect(x: location.x - diameter / 2,
                                           y: location.y - diameter / 2,
                                           width: diameter, height: diameter))
            }
        case .eraser:
            let radius = eraserDiameter / 2
            let circle = CGRect(x: location.x - radius, y: location.y - radius,
                                width: eraserDiameter, height: eraserDiameter)
            if isTouching {
                ctx.setFillColor(UIColor(white: 0.42, alpha: 0.18).cgColor)
                ctx.fillEllipse(in: circle)
            }
            ctx.setStrokeColor(UIColor(white: 0.38, alpha: 0.80).cgColor)
            ctx.setLineWidth(max(1.1, min(2.3, 1.2 * eraserDiameter / 24)))
            ctx.strokeEllipse(in: circle)
            // V100 (#12): Redraw table lines on top of the eraser circle so eraser hover &
            // active erasing smoothly appear UNDERNEATH table lines!
            if !eraserOverdrawTables.isEmpty && fullPage.width > 0 {
                ctx.saveGState()
                ctx.clip(to: circle.insetBy(dx: -3, dy: -3))
                for stroke in eraserOverdrawTables {
                    guard let td = stroke.tableData else { continue }
                    TableGeometry.drawTable(td, appearance: stroke.appearance, in: ctx, frame: fullPage)
                }
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()
    }
}

// A separate, pass-through overlay keeps the projected shadow above every toolbar.
// Renders the silhouette into a compact cached sprite layer and updates position
// and rotation on the GPU with zero full-screen backing store or per-frame redraw.
final class PencilHoverOverlay: UIView {
    var location: CGPoint = .zero
    var azimuth: CGFloat = 0
    var altitude: CGFloat = .pi / 2
    var showShadow = false {
        didSet {
            if !showShadow {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                shadowSpriteLayer.isHidden = true
                CATransaction.commit()
            }
        }
    }

    private let shadowSpriteLayer = CALayer()
    private var renderedTilt: CGFloat = -1
    private var renderedScale: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        shadowSpriteLayer.actions = [
            "position": NSNull(),
            "transform": NSNull(),
            "bounds": NSNull(),
            "anchorPoint": NSNull(),
            "contents": NSNull(),
            "hidden": NSNull(),
            "contentsScale": NSNull(),
        ]
        shadowSpriteLayer.isHidden = true
        layer.addSublayer(shadowSpriteLayer)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = window?.screen.scale ?? UIScreen.main.scale
        shadowSpriteLayer.contentsScale = scale
        if showShadow { updateShadowSprite() }
    }

    override func setNeedsDisplay() {
        updateShadowSprite()
    }

    private func updateShadowSprite() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard showShadow else {
            shadowSpriteLayer.isHidden = true
            return
        }
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let tilt = pow(max(0, min(1, 1 - altitude / (.pi / 2))), 1.5)
        if shadowSpriteLayer.contents == nil ||
            abs(tilt - renderedTilt) > 0.02 ||
            abs(scale - renderedScale) > 0.01 {
            rebuildShadowSprite(tilt: tilt, screenScale: scale)
        }
        shadowSpriteLayer.isHidden = false
        shadowSpriteLayer.position = location
        shadowSpriteLayer.setAffineTransform(CGAffineTransform(rotationAngle: azimuth))
    }

    private func rebuildShadowSprite(tilt: CGFloat, screenScale: CGFloat) {
        // 2.25× the previous silhouette. Upright => short visible shaft;
        // shallow shading => a long projected shaft and correspondingly long fade.
        let scale: CGFloat = 2.25
        // At full sideways tilt the shaft and its fade are 1.5× longer.
        let length = (76 + 92 * tilt) * scale * (1 + 0.5 * tilt)
        // A fixed shaft thickness at EVERY altitude and roll angle.
        let halfWidth: CGFloat = 23
        // Upright => compact triangle; maximum sideways tilt retains V1's
        // 91-point triangle. Only its LENGTH follows the pencil's attitude.
        let shoulderX: CGFloat = 46 + 45 * tilt
        let tipX: CGFloat = 9
        let tipHalfWidth: CGFloat = 6 // Keep the approved rounded nib.
        // Each shoulder uses a *quadratic fillet* controlled by the actual
        // triangle/shaft intersection. Its tangents follow the sloping side
        // and then the horizontal shaft, with no overshoot or flattened tip.
        let cut = min(10, (shoulderX - tipX) * 0.23)
        let tipSlope = (halfWidth - tipHalfWidth) / (shoulderX - tipX)
        let shoulderSide = halfWidth - tipSlope * cut

        let originPadX: CGFloat = 12
        let spriteWidth = ceil(length + originPadX + 6)
        let spriteHeight = ceil(halfWidth * 2 + 8)
        let centerY = spriteHeight / 2
        func p(_ forward: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: originPadX + forward, y: centerY + side)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = screenScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: spriteWidth, height: spriteHeight), format: format)
        let image = renderer.image { rendererContext in
            let ctx = rendererContext.cgContext
            let path = UIBezierPath()
            // Straight triangular flanks until the short shoulder fillet.
            path.move(to: p(tipX, -tipHalfWidth))
            path.addLine(to: p(shoulderX - cut, -shoulderSide))
            path.addQuadCurve(to: p(shoulderX + cut, -halfWidth),
                              controlPoint: p(shoulderX, -halfWidth))
            path.addLine(to: p(length - halfWidth * 0.7, -halfWidth))
            path.addQuadCurve(to: p(length, -halfWidth * 0.3),
                              controlPoint: p(length, -halfWidth))
            path.addLine(to: p(length, halfWidth * 0.3))
            path.addQuadCurve(to: p(length - halfWidth * 0.7, halfWidth),
                              controlPoint: p(length, halfWidth))
            path.addLine(to: p(shoulderX + cut, halfWidth))
            path.addQuadCurve(to: p(shoulderX - cut, shoulderSide),
                              controlPoint: p(shoulderX, halfWidth))
            path.addLine(to: p(tipX, tipHalfWidth))
            path.addQuadCurve(to: p(tipX, -tipHalfWidth), controlPoint: p(-5, 0))
            path.close()
            ctx.saveGState()
            ctx.addPath(path.cgPath)
            ctx.clip()
            // 84% transparent at the tip (was 70%); the far end fades to zero.
            // At a vertical angle the body vanishes quickly; when shading the
            // gradient covers almost the entire, much longer body.
            let fadeEnd = length * (0.65 + 0.35 * tilt) // The longer tip stays visible upright.
            let colors = [UIColor.black.withAlphaComponent(0.16).cgColor,
                          UIColor.black.withAlphaComponent(0.12).cgColor,
                          UIColor.black.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 0.24, 1]) {
                ctx.drawLinearGradient(gradient, start: p(0, 0), end: p(fadeEnd, 0), options: [])
            }
            ctx.restoreGState()
        }
        renderedTilt = tilt
        renderedScale = screenScale
        shadowSpriteLayer.contentsScale = screenScale
        shadowSpriteLayer.bounds = CGRect(x: 0, y: 0, width: spriteWidth, height: spriteHeight)
        shadowSpriteLayer.anchorPoint = CGPoint(x: originPadX / spriteWidth, y: 0.5)
        shadowSpriteLayer.contents = image.cgImage
    }
}

// Screen-space ephemeral laser ink; it never enters page.strokes or undo history.
struct LaserMark {
    var points: [CGPoint]
    let pointMode: Bool
    var pagePoints: [CGPoint]? = nil
    var pathBreaks: Set<Int> = []
    var width: CGFloat = 11
}

final class LaserOverlay: UIView {
    var marks: [LaserMark] = []
    var marksOpacity: CGFloat = 1 { didSet { setNeedsDisplay() } }
    var paper: CGRect = .zero { didSet {
        if paper != oldValue { setNeedsDisplay() }
    } }
    var contentRect: CGRect = .zero { didSet {
        if contentRect != oldValue { setNeedsDisplay() }
    } }
    var exclusionRects: [CGRect] = [] { didSet {
        if exclusionRects != oldValue { setNeedsDisplay() }
    } }
    var hover: CGPoint?
    var contact: CGPoint?
    var pointMode = true

    override func setNeedsDisplay() {
        let hasContent = !marks.isEmpty || hover != nil || contact != nil
        if !hasContent {
            if !isHidden { isHidden = true }
            return
        }
        if isHidden { isHidden = false }
        super.setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !bounds.isEmpty else { return }
        ctx.saveGState()
        // Clip to the full screen (not just the paper) so an active laser
        // sweep stays visible across off-page margins while hiding behind
        // every toolbar and open window.
        ctx.clip(to: bounds)
        for exclusion in exclusionRects {
            let blocked = exclusion.intersection(bounds)
            guard !blocked.isNull, !blocked.isEmpty else { continue }
            let allowed = UIBezierPath(rect: bounds)
            allowed.append(UIBezierPath(rect: blocked))
            allowed.usesEvenOddFillRule = true
            ctx.addPath(allowed.cgPath)
            ctx.clip(using: .evenOdd)
        }
        // Compose all visible strokes into one path so crossings/retracing do
        // not stack red shadows. Gaps at blocked UI are separate subpaths.
        let lines = marks.filter { !$0.pointMode }
        if !lines.isEmpty {
            let combined = CGMutablePath()
            for mark in lines {
                let points = mark.pagePoints?.map { CGPoint(x: paper.minX + $0.x * paper.width,
                                                           y: paper.minY + $0.y * paper.height) } ?? mark.points
                guard points.count > 1 else { continue }
                for index in points.indices {
                    if index == 0 || mark.pathBreaks.contains(index) {
                        combined.move(to: points[index])
                    } else {
                        combined.addLine(to: points[index])
                    }
                }
            }
            ctx.saveGState()
            ctx.setAlpha(marksOpacity)
            drawLine(combined, width: lines.map(\.width).max() ?? 11, in: ctx)
            ctx.restoreGState()
        }
        if let point = contact ?? hover {
            if contact == nil { ctx.saveGState(); ctx.setAlpha(0.48) }
            drawPoint(point, in: ctx)
            if contact == nil { ctx.restoreGState() }
        }
        ctx.restoreGState()
    }

    private func drawPoint(_ point: CGPoint, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 9, color: UIColor.systemRed.cgColor)
        ctx.setFillColor(UIColor.systemRed.cgColor)
        ctx.fillEllipse(in: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12))
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: point.x - 3.5, y: point.y - 3.5,
                                   width: 7, height: 7))
        ctx.restoreGState()
    }

    private func drawLine(_ path: CGPath, width: CGFloat, in ctx: CGContext) {
        guard !path.isEmpty else { return }
        // One continuous opaque white path, one red outline. Overlapping
        // translucent per-segment stamps caused the striped "snake" effect.
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setShadow(offset: .zero, blur: 9, color: UIColor.systemRed.cgColor)
        ctx.setStrokeColor(UIColor.systemRed.cgColor)
        ctx.setLineWidth(width)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(max(4, width - 6))
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

