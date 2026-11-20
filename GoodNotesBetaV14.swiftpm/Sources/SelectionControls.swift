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
                ctx.stroke(CGRect(x: 2, y: 2, width: 17, height: 17))
                ctx.stroke(CGRect(x: 8, y: 8, width: 17, height: 17))
                if action == .duplicate {
                    // White badge cuts the overlapping borders; the plus is
                    // truly visible rather than hidden by a filled template mask.
                    ctx.setBlendMode(.clear)
                    ctx.fillEllipse(in: CGRect(x: 14, y: 14, width: 13, height: 13))
                    ctx.setBlendMode(.normal)
                    ctx.setStrokeColor(UIColor.black.cgColor)
                    ctx.strokeEllipse(in: CGRect(x: 14, y: 14, width: 13, height: 13))
                    ctx.move(to: CGPoint(x: 20.5, y: 16.5))
                    ctx.addLine(to: CGPoint(x: 20.5, y: 24.5))
                    ctx.move(to: CGPoint(x: 16.5, y: 20.5))
                    ctx.addLine(to: CGPoint(x: 24.5, y: 20.5))
                    ctx.strokePath()
                }
            } else {
                // Four small outlined corner nodes joined by straight edges.
                ctx.move(to: CGPoint(x: 7, y: 5)); ctx.addLine(to: CGPoint(x: 21, y: 5))
                ctx.move(to: CGPoint(x: 23, y: 7)); ctx.addLine(to: CGPoint(x: 23, y: 21))
                ctx.move(to: CGPoint(x: 21, y: 23)); ctx.addLine(to: CGPoint(x: 7, y: 23))
                ctx.move(to: CGPoint(x: 5, y: 21)); ctx.addLine(to: CGPoint(x: 5, y: 7))
                ctx.strokePath()
                for x in [2.5, 20.5] {
                    for y in [2.5, 20.5] {
                        ctx.setBlendMode(.clear)
                        ctx.fill(CGRect(x: x, y: y, width: 5, height: 5))
                        ctx.setBlendMode(.normal)
                        ctx.stroke(CGRect(x: x, y: y, width: 5, height: 5))
                    }
                }
            }
        }.withRenderingMode(.alwaysTemplate)
    }
}

final class SelectionActionBar: UIView {
    var onAction: ((SelectionAction) -> Void)?
    var menuProvider: (() -> UIMenu)?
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
            if action == .menu {
                button.showsMenuAsPrimaryAction = true
                button.menu = UIMenu(children: [UIDeferredMenuElement { [weak self] complete in
                    complete(self?.menuProvider?().children ?? [])
                }])
            } else {
                button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
            }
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
