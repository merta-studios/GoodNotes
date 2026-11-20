import UIKit

enum SelectionAction: Equatable, Hashable {
    case duplicate, delete, resize, menu, cut, front, back, copy, paste, screenshot
}

// Small original glyphs for the selection bar. The edit menu itself is UIKit's
// native UIEditMenuInteraction rather than a lookalike custom menu view.
private enum SelectionGlyph {
    static func image(for action: SelectionAction) -> UIImage? {
        if action == .menu { return UIImage(systemName: "ellipsis.circle") }
        if action == .delete { return UIImage(systemName: "trash") }
        if action != .copy && action != .duplicate && action != .resize { return nil }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28))
        return renderer.image { context in
            let ctx = context.cgContext
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineWidth(1.9)
            ctx.setLineJoin(.round)
            if action == .copy || action == .duplicate {
                ctx.stroke(CGRect(x: 3, y: 3, width: 16, height: 16))
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 9, y: 9, width: 16, height: 16))
                ctx.stroke(CGRect(x: 9, y: 9, width: 16, height: 16))
                if action == .duplicate {
                    ctx.move(to: CGPoint(x: 17, y: 13)); ctx.addLine(to: CGPoint(x: 17, y: 21))
                    ctx.move(to: CGPoint(x: 13, y: 17)); ctx.addLine(to: CGPoint(x: 21, y: 17))
                }
            } else {
                ctx.move(to: CGPoint(x: 7, y: 7)); ctx.addLine(to: CGPoint(x: 21, y: 7))
                ctx.addLine(to: CGPoint(x: 21, y: 21)); ctx.addLine(to: CGPoint(x: 7, y: 21))
                ctx.closePath()
                for x in [3.0, 17.0] {
                    for y in [3.0, 17.0] {
                        UIColor.white.setFill()
                        ctx.fill(CGRect(x: x, y: y, width: 8, height: 8))
                        ctx.stroke(CGRect(x: x, y: y, width: 8, height: 8))
                    }
                }
            }
            ctx.strokePath()
        }.withRenderingMode(.alwaysTemplate)
    }
}

final class SelectionActionBar: UIView {
    var onAction: ((SelectionAction) -> Void)?
    private(set) var buttons: [(SelectionAction, AccessoryButton)] = []
    var resizing = false { didSet { setNeedsLayout() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.surface
        layer.borderWidth = 1
        layer.borderColor = AppTheme.border.cgColor
        layer.cornerRadius = 20
        for action in [SelectionAction.copy, .duplicate, .resize, .menu] {
            let button = AccessoryButton(frame: .zero)
            button.setImage(SelectionGlyph.image(for: action), for: .normal)
            button.tintColor = AppTheme.ink
            button.accessibilityLabel = [SelectionAction.copy: "Kopieren",
                                         .duplicate: "Duplizieren",
                                         .resize: "Größe anpassen",
                                         .menu: "Weitere Aktionen"][action]
            button.layer.cornerRadius = 18 // A round gray hover, never a rectangle.
            button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
            buttons.append((action, button))
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let shown = buttons.filter { !resizing || $0.0 != .resize }
        for (index, pair) in shown.enumerated() {
            pair.1.isHidden = false
            pair.1.frame = CGRect(x: 7 + CGFloat(index) * 43, y: 2,
                                  width: 36, height: 36)
        }
        if resizing { buttons.first { $0.0 == .resize }?.1.isHidden = true }
    }
    @objc private func pressed(_ sender: AccessoryButton) {
        guard let action = buttons.first(where: { $0.1 === sender })?.0 else { return }
        onAction?(action)
    }
}
