import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: - V136: Unified paper motion
//
// UIScrollView/Core Animation owns the visible paper during zoom bounce,
// rubber-band release, inset/offset correction, sidebar/window layout and
// page jumps. The old implementation followed that motion with a display
// link and/or wrote destination geometry into overlays, which made paper and
// ink disagree for the duration of the animation.
//
// `PaperMotionLayer` exposes the visible paper rectangle as four animatable
// CALayer properties. Core Animation interpolates them in the SAME animation
// context as the native paper. A main-thread display link samples its current
// presentation for the consumers, because CA may call display() off-main.
// No second inset/offset spring is involved.
protocol PaperMotionDisplayTarget: AnyObject, CAAnimationDelegate {
    func paperMotionDisplay(_ rect: CGRect)
    func paperMotionAnimationStarted(key: String)
    func paperMotionAnimationStopped(key: String)
    var paperMotionGeneration: UInt64 { get }
    var paperMotionIsAnimating: Bool { get }
}

final class PaperMotionLayer: CALayer {
    @NSManaged var paperX: CGFloat
    @NSManaged var paperY: CGFloat
    @NSManaged var paperWidth: CGFloat
    @NSManaged var paperHeight: CGFloat

    weak var displayTarget: PaperMotionDisplayTarget?

    static let keys = ["paperX", "paperY", "paperWidth", "paperHeight"]

    override init() {
        super.init()
    }

    override init(layer: Any) {
        // The target belongs to the model layer only. Presentation copies do
        // not emit callbacks and must not access UIKit/coordinator references.
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override class func needsDisplay(forKey key: String) -> Bool {
        if keys.contains(key) { return true }
        return super.needsDisplay(forKey: key)
    }

    override class func defaultValue(forKey key: String) -> Any? {
        if keys.contains(key) { return CGFloat(0) }
        return super.defaultValue(forKey: key)
    }

    override func action(forKey event: String) -> CAAction? {
        guard PaperMotionLayer.keys.contains(event) else {
            return super.action(forKey: event)
        }
        // This action consults UIView and coordinator state, both main-thread-only.
        guard Thread.isMainThread else { return nil }
        // Do not request a presentation copy for an action-disabled write.
        if CATransaction.disableActions() { return nil }
        // Adopt the animation UIKit/Core Animation is already using for the
        // paper (bounds/position/transform). This is what keeps the consumers
        // in the same transaction instead of a guessed duration.
        // The layer is a UIView's backing layer, so ask the host view for
        // the action UIKit would use for a normal animatable property in the
        // CURRENT animation context. This is the supported bridge into
        // scrollViewDidZoom's one-shot bounce callback.
        let viewAction = (delegate as? UIView)?.action(for: self, forKey: "bounds") as? CAAnimation
        let contextAction = viewAction ??
            (super.action(forKey: event) as? CAAnimation) ??
            (super.action(forKey: "bounds") as? CAAnimation) ??
            (super.action(forKey: "position") as? CAAnimation) ??
            (super.action(forKey: "opacity") as? CAAnimation)
        var source = contextAction
        if source == nil {
            let inherited = UIView.inheritedAnimationDuration
            let timing = CATransaction.animationTimingFunction()
            guard inherited > 0.001 || timing != nil else { return nil }
            let duration = inherited > 0.001
                ? inherited : CATransaction.animationDuration()
            let fallback = CABasicAnimation(keyPath: event)
            fallback.duration = duration
            fallback.timingFunction = timing
            source = fallback
        }
        guard let animation = source?.copy() as? CABasicAnimation else { return nil }
        animation.keyPath = event
        animation.fromValue = (presentation() ?? self).value(forKey: event)
        animation.toValue = nil
        animation.isAdditive = false
        animation.isCumulative = false
        animation.delegate = displayTarget
        if let token = displayTarget?.paperMotionGeneration {
            animation.setValue(NSNumber(value: token),
                               forKey: "paperMotionGeneration")
        }
        displayTarget?.paperMotionAnimationStarted(key: event)
        return animation
    }

    override func display() {
        // Core Animation can invoke this on concurrent image-provider threads.
        // Never read coordinator state or mutate UIKit from this callback.
        // The main-thread display link below samples the presentation instead.
        super.display()
    }
}

final class PaperMotionHostView: UIView {
    override class var layerClass: AnyClass { PaperMotionLayer.self }
    var motionLayer: PaperMotionLayer { layer as! PaperMotionLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        motionLayer.contentsScale = UIScreen.main.scale
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
}

final class PaperMotionCoordinator: NSObject, PaperMotionDisplayTarget {
    let hostView = PaperMotionHostView(frame: .zero)
    private var layer: PaperMotionLayer { hostView.motionLayer }

    private(set) var current: CGRect = .zero
    private(set) var target: CGRect = .zero
    private(set) var hasValidFrame = false
    private(set) var isAnimating = false

    /// V153 (#1 re-fix): The rectangle currently ON SCREEN — the live
    /// presentation sample while animating, otherwise the last committed
    /// (`current`) rect. This is the exact truth the per-frame consumers
    /// (`applyPaperMotionFrame`) receive, so a gesture anchor derived from
    /// it can never disagree with the visible paper.
    var displayedRect: CGRect? {
        guard hasValidFrame else { return nil }
        if isAnimating, let presentation = layer.presentation() {
            let rect = CGRect(x: presentation.paperX, y: presentation.paperY,
                              width: presentation.paperWidth,
                              height: presentation.paperHeight)
            if rect.width > 1, rect.height > 1,
               rect.minX.isFinite, rect.minY.isFinite {
                return rect
            }
        }
        return current
    }

    private var generation: UInt64 = 0
    private var startedKeys = Set<String>()
    private var pendingKeys = Set<String>()
    private var completion: (() -> Void)?
    private var presentationLink: CADisplayLink?

    var onDisplay: ((CGRect) -> Void)?
    var onFinish: (() -> Void)?

    override init() {
        super.init()
        layer.displayTarget = self
    }

    func setHostFrame(_ frame: CGRect) {
        guard hostView.frame != frame else { return }
        UIView.performWithoutAnimation {
            hostView.frame = frame
            layer.frame = hostView.bounds
        }
    }

    func setCurrent(_ rect: CGRect, notify: Bool) {
        guard rect.width.isFinite, rect.height.isFinite,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width > 0, rect.height > 0 else { return }
        stopPresentationLink()
        generation &+= 1
        startedKeys.removeAll()
        pendingKeys.removeAll()
        completion = nil
        isAnimating = false
        current = rect
        target = rect
        hasValidFrame = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in PaperMotionLayer.keys {
            layer.removeAnimation(forKey: key)
        }
        layer.paperX = rect.minX
        layer.paperY = rect.minY
        layer.paperWidth = rect.width
        layer.paperHeight = rect.height
        CATransaction.commit()
        if notify { onDisplay?(rect) }
    }

    /// Sets the target inside the caller's current UIKit/CA animation context.
    /// Used by `scrollViewDidZoom`, sidebar/window layout and other native
    /// animations. If no action is produced, the target is committed on the
    /// next main-loop turn instead of leaving consumers in limbo.
    func animateInCurrentContext(to rect: CGRect, completion: (() -> Void)? = nil) {
        guard beginAnimation(to: rect, completion: completion) else { return }
        let token = generation
        writeTarget(rect)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token, self.isAnimating,
                  self.startedKeys.isEmpty else { return }
            self.finishAnimation()
        }
    }

    /// Starts a self-contained animation for app-driven motion (page jumps,
    /// zoom-box correction). When called from inside a UIKit animation block,
    /// it joins that block instead of creating a competing animation.
    func animate(to rect: CGRect, duration: TimeInterval,
                     beforeWrite: (() -> Void)? = nil,
                     completion: (() -> Void)? = nil) {
        if UIView.inheritedAnimationDuration > 0.001 {
            beforeWrite?()
            animateInCurrentContext(to: rect, completion: completion)
            return
        }
        guard beginAnimation(to: rect, completion: completion) else { return }
        let token = generation
        UIView.animate(
            withDuration: max(0.08, duration),
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]
        ) {
            beforeWrite?()
            self.writeTarget(rect)
        } completion: { [weak self] _ in
            guard let self, self.generation == token else { return }
            self.finishAnimation()
        }
    }

    private func beginAnimation(to rect: CGRect, completion: (() -> Void)?) -> Bool {
        guard rect.width.isFinite, rect.height.isFinite,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width > 0, rect.height > 0 else { return false }
        if !hasValidFrame {
            setCurrent(rect, notify: true)
            completion?()
            onFinish?()
            return false
        }
        let changed = abs(rect.minX - current.minX) > 0.001 ||
            abs(rect.minY - current.minY) > 0.001 ||
            abs(rect.width - current.width) > 0.001 ||
            abs(rect.height - current.height) > 0.001
        guard changed else {
            target = rect
            completion?()
            onFinish?()
            return false
        }
        generation &+= 1
        startedKeys.removeAll()
        pendingKeys.removeAll()
        self.completion = completion
        isAnimating = true
        target = rect
        startPresentationLink()
        scheduleSafetyFinish(after: 1.5)
        return true
    }

    /// Mirrors the exact CAAnimation UIKit attached to the native paper.
    /// This is the preferred path for zoom bounce and rubber-band release:
    /// duration, timing curve and spring parameters are UIKit's own, so the
    /// consumers cannot drift or finish on a different frame.
    func animate(mirroring source: CAAnimation, to rect: CGRect,
                 completion: (() -> Void)? = nil) {
        guard beginAnimation(to: rect, completion: completion) else { return }
        let token = generation
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in PaperMotionLayer.keys {
            let animation: CAAnimation
            if let property = source as? CABasicAnimation,
               let copy = property.copy() as? CABasicAnimation {
                copy.keyPath = key
                copy.fromValue = (layer.presentation() ?? layer).value(forKey: key)
                copy.toValue = targetValue(for: key, in: rect)
                copy.isAdditive = false
                copy.isCumulative = false
                animation = copy
            } else {
                let basic = CABasicAnimation(keyPath: key)
                let duration = source.duration > 0 ? source.duration : 0.25
                basic.duration = duration
                basic.beginTime = source.beginTime > 0
                    ? source.beginTime : CACurrentMediaTime()
                basic.timeOffset = source.timeOffset
                basic.repeatCount = source.repeatCount
                basic.repeatDuration = source.repeatDuration
                basic.autoreverses = source.autoreverses
                basic.fillMode = source.fillMode
                basic.timingFunction = source.timingFunction
                basic.fromValue = (layer.presentation() ?? layer).value(forKey: key)
                basic.toValue = targetValue(for: key, in: rect)
                animation = basic
            }
            animation.delegate = self
            animation.setValue(NSNumber(value: generation), forKey: "paperMotionGeneration")
            startedKeys.insert(key)
            pendingKeys.insert(key)
            layer.add(animation, forKey: key)
        }
        writeTarget(rect)
        CATransaction.commit()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token, self.isAnimating,
                  self.pendingKeys.isEmpty, !self.startedKeys.isEmpty else { return }
            self.finishAnimation()
        }
    }

    private func targetValue(for key: String, in rect: CGRect) -> CGFloat {
        switch key {
        case "paperX": return rect.minX
        case "paperY": return rect.minY
        case "paperWidth": return rect.width
        case "paperHeight": return rect.height
        default: return 0
        }
    }

    private func writeTarget(_ rect: CGRect) {
        layer.paperX = rect.minX
        layer.paperY = rect.minY
        layer.paperWidth = rect.width
        layer.paperHeight = rect.height
    }

    func cancel() {
        guard isAnimating else { return }
        let visible = layer.presentation().map { presentation in
            CGRect(x: presentation.paperX, y: presentation.paperY,
                   width: presentation.paperWidth, height: presentation.paperHeight)
        } ?? current
        setCurrent(visible, notify: false)
    }

    private func finishAnimation() {
        guard isAnimating else { return }
        stopPresentationLink()
        isAnimating = false
        safetyGeneration &+= 1
        current = target
        hasValidFrame = true
        startedKeys.removeAll()
        pendingKeys.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in PaperMotionLayer.keys {
            layer.removeAnimation(forKey: key)
        }
        layer.paperX = target.minX
        layer.paperY = target.minY
        layer.paperWidth = target.width
        layer.paperHeight = target.height
        CATransaction.commit()
        let done = completion
        completion = nil
        done?()
        onFinish?()
    }

    private var safetyGeneration: UInt64 = 0

    private func scheduleSafetyFinish(after delay: TimeInterval) {
        safetyGeneration &+= 1
        let token = safetyGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.2, delay)) { [weak self] in
            guard let self, self.isAnimating,
                  self.safetyGeneration == token else { return }
            self.finishAnimation()
        }
    }

    // Core Animation's display callbacks may run concurrently off-main.
    // UIKit/Metal consumers and generation bookkeeping stay on main, with
    // at most one current presentation sample per display refresh.
    private func startPresentationLink() {
        stopPresentationLink()
        let link = CADisplayLink(target: self, selector: #selector(samplePresentation(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        presentationLink = link
    }

    private func stopPresentationLink() {
        presentationLink?.invalidate()
        presentationLink = nil
    }

    @objc private func samplePresentation(_ link: CADisplayLink) {
        guard isAnimating, let presentation = layer.presentation() else { return }
        paperMotionDisplay(CGRect(x: presentation.paperX, y: presentation.paperY,
                                  width: presentation.paperWidth, height: presentation.paperHeight))
    }

    // MARK: PaperMotionDisplayTarget

    var paperMotionGeneration: UInt64 { generation }
    var paperMotionIsAnimating: Bool { isAnimating }

    func paperMotionDisplay(_ rect: CGRect) {
        guard rect.width > 0, rect.height > 0,
              rect.minX.isFinite, rect.minY.isFinite else { return }
        current = rect
        hasValidFrame = true
        onDisplay?(rect)
    }

    func paperMotionAnimationStarted(key: String) {
        startedKeys.insert(key)
        pendingKeys.insert(key)
    }

    func paperMotionAnimationStopped(key: String) {
        pendingKeys.remove(key)
        guard isAnimating, !startedKeys.isEmpty, pendingKeys.isEmpty else {
            return
        }
        finishAnimation()
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.animationDidStop(anim, finished: flag) }
            return
        }
        guard flag, let key = (anim as? CAPropertyAnimation)?.keyPath else { return }
        if let token = (anim.value(forKey: "paperMotionGeneration") as? NSNumber)?.uint64Value,
           token != generation { return }
        paperMotionAnimationStopped(key: key)
    }
}
