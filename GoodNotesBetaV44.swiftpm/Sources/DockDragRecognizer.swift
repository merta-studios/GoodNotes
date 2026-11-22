import UIKit

// Track the original touch in WINDOW coordinates. The dock itself moves and
// changes size during this gesture, so measuring in view coordinates feeds its
// motion back into the recognizer and makes a second docking attempt jitter.
final class DockDragRecognizer: UIGestureRecognizer {
    private var tracked: UITouch?
    private var origin: CGPoint = .zero
    private let activationDistance: CGFloat = 32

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
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        let point = tracked.location(in: view?.window)
        if state == .possible {
            if hypot(point.x - origin.x, point.y - origin.y) >= activationDistance {
                state = .began
            }
        } else if state == .began || state == .changed { state = .changed }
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
    }
}
