import UIKit

// Hosted inside the SAME AccessoryBubble as Lasso and eraser modes. There is no
// second UIKit popover presentation, shadow or delayed second appearance.
protocol BubbleHostedPanel: AnyObject {
    var onBubbleDismiss: (() -> Void)? { get set }
    var onBubbleSizeChange: (() -> Void)? { get set }
}

enum PopoverChrome {
    static func dismiss(_ panel: UIViewController?) {
        guard let panel else { return }
        if let hosted = panel as? BubbleHostedPanel {
            hosted.onBubbleDismiss?()
        } else {
            panel.dismiss(animated: false)
        }
    }
}
