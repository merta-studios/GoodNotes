import UIKit

// UIKit positions this view and its arrow. Unlike a border on the content
// controller, one closed outline follows the pointer without crossing its base.
final class PopoverBubbleBackgroundView: UIPopoverBackgroundView {
    override class func arrowBase() -> CGFloat { 26 }
    override class var wantsDefaultContentAppearance: Bool { false }
    override class func arrowHeight() -> CGFloat { 12 }
    override class func contentViewInsets() -> UIEdgeInsets {
        UIEdgeInsets(top: 7, left: 7, bottom: 7, right: 7)
    }
    private var direction: UIPopoverArrowDirection = .any
    private var offset: CGFloat = 0
    override var arrowDirection: UIPopoverArrowDirection {
        get { direction }
        set { direction = newValue; setNeedsLayout() }
    }
    override var arrowOffset: CGFloat {
        get { offset }
        set { offset = newValue; setNeedsLayout() }
    }
    private let outline = CAShapeLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        alpha = 0 // No native white flash before the custom pop animation.
        outline.lineWidth = 0.9
        outline.shadowColor = UIColor.black.cgColor
        outline.shadowOpacity = 0.18
        outline.shadowRadius = 15
        outline.shadowOffset = CGSize(width: 0, height: 8)
        layer.addSublayer(outline)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (surface: Self, _: UITraitCollection) in surface.setNeedsLayout()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let h = Self.arrowHeight(), half = Self.arrowBase() / 2
        let up = direction == .up, down = direction == .down
        let left = direction == .left, right = direction == .right
        let box = bounds.inset(by: UIEdgeInsets(top: up ? h : 0,
            left: left ? h : 0, bottom: down ? h : 0, right: right ? h : 0))
        let r: CGFloat = 22
        let x = min(max(box.minX + r + half, box.midX + offset), box.maxX - r - half)
        let y = min(max(box.minY + r + half, box.midY + offset), box.maxY - r - half)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: box.minX + r, y: box.minY))
        if up {
            path.addLine(to: CGPoint(x: x - half, y: box.minY))
            path.addLine(to: CGPoint(x: x, y: bounds.minY))
            path.addLine(to: CGPoint(x: x + half, y: box.minY))
        }
        path.addLine(to: CGPoint(x: box.maxX - r, y: box.minY))
        path.addQuadCurve(to: CGPoint(x: box.maxX, y: box.minY + r),
                          controlPoint: CGPoint(x: box.maxX, y: box.minY))
        if right {
            path.addLine(to: CGPoint(x: box.maxX, y: y - half))
            path.addLine(to: CGPoint(x: bounds.maxX, y: y))
            path.addLine(to: CGPoint(x: box.maxX, y: y + half))
        }
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - r))
        path.addQuadCurve(to: CGPoint(x: box.maxX - r, y: box.maxY),
                          controlPoint: CGPoint(x: box.maxX, y: box.maxY))
        if down {
            path.addLine(to: CGPoint(x: x + half, y: box.maxY))
            path.addLine(to: CGPoint(x: x, y: bounds.maxY))
            path.addLine(to: CGPoint(x: x - half, y: box.maxY))
        }
        path.addLine(to: CGPoint(x: box.minX + r, y: box.maxY))
        path.addQuadCurve(to: CGPoint(x: box.minX, y: box.maxY - r),
                          controlPoint: CGPoint(x: box.minX, y: box.maxY))
        if left {
            path.addLine(to: CGPoint(x: box.minX, y: y + half))
            path.addLine(to: CGPoint(x: bounds.minX, y: y))
            path.addLine(to: CGPoint(x: box.minX, y: y - half))
        }
        path.addLine(to: CGPoint(x: box.minX, y: box.minY + r))
        path.addQuadCurve(to: CGPoint(x: box.minX + r, y: box.minY),
                          controlPoint: CGPoint(x: box.minX, y: box.minY))
        path.close()
        outline.frame = bounds
        outline.path = path.cgPath
        outline.shadowPath = path.cgPath
        outline.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
        outline.strokeColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
    }
}

enum PopoverChrome {
    static func present(_ panel: UIViewController, from presenter: UIViewController) {
        panel.popoverPresentationController?.popoverBackgroundViewClass = PopoverBubbleBackgroundView.self
        // UIKit's default presentation scales the popover's layout from zero.
        // Present at its final size first, then animate its entire container,
        // including the arrow and its shadow, exactly like AccessoryBubble.
        panel.loadViewIfNeeded()
        panel.view.layoutIfNeeded()
        panel.view.alpha = 0
        // Pre-layout ensures native UIKit has its final size before appearing;
        // animate only the complete bubble from the arrow, never its contents.
        presenter.present(panel, animated: false) {
            guard let surface = panel.popoverPresentationController?.containerView else {
                return
            }
            surface.layer.removeAllAnimations()
            surface.layer.shadowOpacity = 0 // AccessoryBubble's sole, soft outline shadow.
            surface.layoutIfNeeded()
            surface.alpha = 0
            func showBackground(in view: UIView) {
                if view is PopoverBubbleBackgroundView { view.alpha = 1 }
                view.subviews.forEach(showBackground)
            }
            showBackground(in: surface)
            panel.view.alpha = 1
            let edge = panel.popoverPresentationController?.arrowDirection ?? .up
            let anchor = CGPoint(x: edge == .left ? 0 : edge == .right ? 1 : 0.5,
                                 y: edge == .up ? 0 : edge == .down ? 1 : 0.5)
            let old = CGPoint(x: surface.bounds.width * surface.layer.anchorPoint.x,
                              y: surface.bounds.height * surface.layer.anchorPoint.y)
            let new = CGPoint(x: surface.bounds.width * anchor.x,
                              y: surface.bounds.height * anchor.y)
            surface.layer.position = CGPoint(x: surface.layer.position.x + new.x - old.x,
                                             y: surface.layer.position.y + new.y - old.y)
            surface.layer.anchorPoint = anchor
            surface.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                surface.alpha = 1
                surface.transform = .identity
            }
        }
    }
    static func dismiss(_ panel: UIViewController?) {
        guard let panel else { return }
        guard let surface = panel.popoverPresentationController?.containerView else {
            panel.dismiss(animated: false); return
        }
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            surface.alpha = 0
            surface.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        } completion: { _ in panel.dismiss(animated: false) }
    }
}
