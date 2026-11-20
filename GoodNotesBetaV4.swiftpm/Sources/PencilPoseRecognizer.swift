import UIKit

// Continuous, non-cancelling observer on the NotebookView ancestor. UIKit routes
// child-control Pencil touches through it even when NotebookView.touchesMoved
// does not run (e.g. toolbar buttons and the movable accessory).
final class PencilPoseRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onPose: ((UITouch, Bool) -> Void)?

    init() {
        super.init(target: nil, action: nil)
        delegate = self
    }

    required init?(coder: NSCoder) {
        // UIGestureRecognizer.init(coder:) is NOT designated. UIKit requires
        // subclasses to call init(target:action:) from either initializer.
        super.init(target: nil, action: nil)
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        onPose?(touch, true)
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        onPose?(touch, true)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { onPose?(touch, false) }
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { onPose?(touch, false) }
        state = .cancelled
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}
