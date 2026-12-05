import UIKit

// Track the original touch in WINDOW coordinates. The dock itself moves and
// changes size during this gesture, so measuring in view coordinates feeds its
// motion back into the recognizer and makes a second docking attempt jitter.
public final class DockDragRecognizer: UIGestureRecognizer {
    /// V103 (#10) / V104 (#6): Scroll axis active under the touch start point,
    /// enabling strict mutual exclusion between scrolling along the bar and
    /// undocking perpendicular off the bar.
    public enum ScrollAxis {
        case none
        case horizontal
        case vertical
    }

    public var scrollAxisForStart: ((CGPoint) -> ScrollAxis)?
    public var shouldAbortDrag: (() -> Bool)?
    /// Fired immediately when perpendicular undock drag wins so any enclosing or
    /// nested scroll view pan gesture is cancelled on the same frame (never both!).
    public var onDidBeginDrag: (() -> Void)?

    private var tracked: UITouch?
    private var origin: CGPoint = .zero
    private var activeScrollAxis: ScrollAxis = .none
    private let activationDistance: CGFloat = 28

    public func fingerLocation(in target: UIView) -> CGPoint {
        tracked?.location(in: target) ?? .zero
    }

    public func initialLocation(in target: UIView) -> CGPoint {
        guard let window = view?.window else { return .zero }
        return window.convert(origin, to: target)
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, let touch = touches.first else { return }
        tracked = touch
        origin = touch.location(in: view?.window)
        activeScrollAxis = scrollAxisForStart?(origin) ?? .none
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        if state == .possible && shouldAbortDrag?() == true {
            state = .failed
            return
        }
        let point = tracked.location(in: view?.window)
        if state == .possible {
            let dx = abs(point.x - origin.x)
            let dy = abs(point.y - origin.y)
            switch activeScrollAxis {
            case .none:
                if hypot(dx, dy) >= activationDistance {
                    state = .began
                    onDidBeginDrag?()
                }
            case .horizontal:
                // Strict mutual exclusion: horizontal motion = scroll ONLY; vertical pull = undock ONLY.
                guard max(dx, dy) >= 8 else { return }
                if dx >= dy * 0.95 {
                    state = .failed
                } else if dy >= 15 && dy > dx * 1.15 {
                    state = .began
                    onDidBeginDrag?()
                }
            case .vertical:
                // V104 (#6): In scrollable low-height side-docked Bar 3, vertical motion =
                // scroll ONLY; sideways horizontal pull off the bar = undock Bar 3 ONLY!
                guard max(dx, dy) >= 8 else { return }
                if dy >= dx * 0.95 {
                    state = .failed
                } else if dx >= 15 && dx > dy * 1.15 {
                    state = .began
                    onDidBeginDrag?()
                }
            }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        state = state == .possible ? .failed : .ended
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        state = state == .possible ? .failed : .cancelled
    }

    public override func reset() {
        super.reset()
        tracked = nil
        activeScrollAxis = .none
    }
}
