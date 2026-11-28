import UIKit

// Track the original touch in WINDOW coordinates. The dock itself moves and
// changes size during this gesture, so measuring in view coordinates feeds its
// motion back into the recognizer and makes a second docking attempt jitter.
final class DockDragRecognizer: UIGestureRecognizer {
    /// V103 (#10): Scroll axis active under the touch start point, enabling smart
    /// scroll-vs-undock disambiguation (scroll along axis; pull perpendicular to undock).
    enum ScrollAxis {
        case none
        case horizontal
        case vertical
    }

    var scrollAxisForStart: ((CGPoint) -> ScrollAxis)?
    var shouldAbortDrag: (() -> Bool)?

    private var tracked: UITouch?
    private var origin: CGPoint = .zero
    private var activeScrollAxis: ScrollAxis = .none
    private let activationDistance: CGFloat = 28

    func fingerLocation(in target: UIView) -> CGPoint {
        tracked?.location(in: target) ?? .zero
    }

    func initialLocation(in target: UIView) -> CGPoint {
        guard let window = view?.window else { return .zero }
        return window.convert(origin, to: target)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, let touch = touches.first else { return }
        tracked = touch
        origin = touch.location(in: view?.window)
        activeScrollAxis = scrollAxisForStart?(origin) ?? .none
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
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
                }
            case .horizontal:
                // Predominantly horizontal motion -> let horizontal scroll own the gesture.
                if dx >= 10 && dx > dy * 1.15 {
                    state = .failed
                } else if dy >= 22 && dy >= dx * 0.85 {
                    // Pulling perpendicular off the bar -> undock smoothly!
                    state = .began
                }
            case .vertical:
                // Predominantly vertical motion -> let vertical scroll own the gesture.
                if dy >= 10 && dy > dx * 1.15 {
                    state = .failed
                } else if dx >= 22 && dx >= dy * 0.85 {
                    // Pulling sideways off the docked bar -> undock smoothly!
                    state = .began
                }
            }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        state = state == .possible ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        tracked = nil
        activeScrollAxis = .none
    }
}
