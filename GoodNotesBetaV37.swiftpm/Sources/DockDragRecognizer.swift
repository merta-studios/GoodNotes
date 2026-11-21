import UIKit

// A normal UIPanGestureRecognizer begins after only a few points and cancels
// Pencil taps on Bar 3. Stay possible until the input really travels 32 pt.
final class DockDragRecognizer: UIGestureRecognizer {
    private var tracked: UITouch?
    private var origin: CGPoint = .zero
    private let activationDistance: CGFloat = 32

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, let touch = touches.first else { return }
        tracked = touch
        origin = touch.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        let point = tracked.location(in: view)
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
