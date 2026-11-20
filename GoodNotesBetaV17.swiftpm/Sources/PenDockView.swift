import UIKit

// The Bar-3 inking controls are independent of the eraser dock. The color
// scroller consumes its own pan; dragging on the surrounding bar still docks it.
final class PenDockView: UIView {
    let colorsScroll = UIScrollView()
    var onFamily: ((PenFamily, Bool, AccessoryButton) -> Void)?
    var onSize: ((Int, Bool, AccessoryButton) -> Void)?
    var onColor: ((Int, Bool, AccessoryButton) -> Void)?
    var onAddColor: ((AccessoryButton) -> Void)?
    var onReorder: ((Int, Int, AccessoryButton) -> Void)?
    var onReorderEnd: (() -> Void)?
    private var familyButtons: [(PenFamily, FittedIconButton)] = []
    private var sizes: [AccessoryButton] = []
    private var swatches: [AccessoryButton] = []
    private let divider = UIView()
    var mainKind = "ballpoint"
    private var orientation: CGFloat = 0
    private var family: PenFamily = .main
    private var state = PenFamilyOptions.defaults(.main)
    private var isReordering = false
    private var reorderIndex = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        for kind in PenFamily.allCases {
            let button = FittedIconButton(frame: .zero)
            button.accessibilityLabel = kind.title
            button.layer.cornerRadius = 10
            button.addTarget(self, action: #selector(pressedFamily(_:)), for: .touchUpInside)
            familyButtons.append((kind, button))
            addSubview(button)
        }
        divider.backgroundColor = AppTheme.border
        addSubview(divider)
        for index in 0..<3 {
            let button = AccessoryButton(frame: .zero)
            button.tag = index
            button.layer.cornerRadius = 10
            button.addTarget(self, action: #selector(pressedSize(_:)), for: .touchUpInside)
            sizes.append(button)
            addSubview(button)
        }
        colorsScroll.showsHorizontalScrollIndicator = false
        colorsScroll.alwaysBounceHorizontal = true
        colorsScroll.delaysContentTouches = false
        addSubview(colorsScroll)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func display(_ newFamily: PenFamily, options: PenFamilyOptions) {
        let changingFamily = family != newFamily && window != nil && bounds.width > 0
        if changingFamily { layoutIfNeeded() }
        family = newFamily
        state = options
        for (kind, button) in familyButtons {
            let icon: String
            if kind == .main {
                switch mainKind {
                case "fountain": icon = "Fountain"
                case "brush": icon = "Brush"
                default: icon = "Ballpoint"
                }
            } else {
                icon = kind.icon
            }
            let isActive = kind == newFamily
            let asset = UIImage(named: icon, in: .module, compatibleWith: nil)
            button.setArtwork(asset)
            button.iconSize = 25
            button.iconTrailingSpace = isActive ? 16 : 0
            button.isSelectedMode = isActive
            button.accessibilityLabel = kind.title + (isActive ? ", ausgewählt" : "")
        }
        for (index, button) in sizes.enumerated() {
            button.isSelectedMode = state.activeSize == index
            button.setImage(sizeGlyph(index: index), for: .normal)
            button.accessibilityLabel = "Stiftstärke \(index + 1): \(state.sizes[index]) Millimeter"
        }
        rebuildColors()
        setNeedsLayout()
        if changingFamily {
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
        }
    }

    // Width caps the visible swatches at 7.5 but allows horizontal scrolling.
    func preferredWidth() -> CGFloat {
        let toolWidth: CGFloat = 5 * 43 + 5
        let sizeWidth: CGFloat = 3 * 41 + 9
        let visibleColors = min(CGFloat(7.5), CGFloat(state.colors.count + 1))
        let paletteWidth: CGFloat = visibleColors * 37 + 12
        return toolWidth + sizeWidth + paletteWidth
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let y = (bounds.height - 36) / 2
        var x: CGFloat = 7
        for (kind, button) in familyButtons {
            let width: CGFloat = kind == family ? 53 : 36
            button.frame = CGRect(x: x, y: y, width: width, height: 36)
            x += width + 5
            if kind == family {
                // The chevron lives in the button image's spare right slot.
                let existing = button.viewWithTag(501) as? UIImageView
                let arrow = existing ?? UIImageView(image: UIImage(systemName: "chevron.down"))
                arrow.tag = 501
                arrow.tintColor = .white
                arrow.isUserInteractionEnabled = false
                if existing == nil { button.addSubview(arrow) }
                arrow.frame = CGRect(x: width - 17, y: 12, width: 11, height: 11)
            } else { button.viewWithTag(501)?.removeFromSuperview() }
        }
        divider.frame = CGRect(x: x + 1, y: 7, width: 1, height: bounds.height - 14)
        x += 11
        for button in sizes {
            button.frame = CGRect(x: x, y: y, width: 36, height: 36)
            x += 41
        }
        colorsScroll.frame = CGRect(x: x + 5, y: 3,
                                    width: max(1, bounds.width - x - 11), height: bounds.height - 6)
        for (index, button) in swatches.enumerated() {
            button.frame = CGRect(x: CGFloat(index) * 37, y: 2, width: 34, height: 34)
        }
        colorsScroll.contentSize = CGSize(width: CGFloat(swatches.count) * 37, height: 40)
    }

    private var interactiveButtons: [AccessoryButton] {
        var buttons: [AccessoryButton] = familyButtons.map { $0.1 as AccessoryButton }
        buttons.append(contentsOf: sizes)
        buttons.append(contentsOf: swatches)
        return buttons
    }

    func setOrientation(_ angle: CGFloat) {
        orientation = angle
        let transform = CGAffineTransform(rotationAngle: angle)
        for button in interactiveButtons { button.restingTransform = transform }
    }

    func hover(at point: CGPoint, active: Bool) {
        for button in interactiveButtons {
            let p = button.convert(point, from: self)
            button.isPencilHovered = active && !button.isHidden && button.bounds.contains(p)
        }
    }

    func moveSwatch(from: Int, to: Int) {
        guard from != to, state.colors.indices.contains(from),
              state.colors.indices.contains(to) else { return }
        state.colors.swapAt(from, to)
        if state.activeColor == from { state.activeColor = to }
        else if state.activeColor == to { state.activeColor = from }
        swatches.swapAt(from, to)
        for (index, button) in swatches.enumerated() where button.tag >= 0 {
            button.tag = index
        }
        setNeedsLayout()
    }

    private func rebuildColors() {
        swatches.forEach { $0.removeFromSuperview() }
        swatches.removeAll()
        for (index, hex) in state.colors.enumerated() {
            let button = AccessoryButton(frame: .zero)
            button.tag = index
            button.restingColor = .clear
            button.layer.cornerRadius = 10
            button.clipsToBounds = false
            button.accessibilityLabel = "Farbe \(index + 1)"
            let dot = UIView(frame: CGRect(x: 5, y: 5, width: 24, height: 24))
            dot.isUserInteractionEnabled = false
            dot.backgroundColor = PenPalette.color(hex)
            dot.layer.cornerRadius = family == .tape ? 5 : 12
            dot.layer.borderWidth = index == state.activeColor ? 2 : 0.8
            let borderColor: UIColor = index == state.activeColor ?
                .systemGray : UIColor.black.withAlphaComponent(0.2)
            dot.layer.borderColor = borderColor.cgColor
            dot.layer.shadowColor = UIColor.black.cgColor
            dot.layer.shadowOffset = CGSize(width: 0, height: -1)
            dot.layer.shadowOpacity = 0.13
            dot.layer.shadowRadius = 1.5
            button.addSubview(dot)
            if index == state.activeColor {
                let arrow = UIImageView(image: UIImage(systemName: "chevron.down"))
                let isLight = hex == "FFFFFF" || hex == "E3E2DD" || family.usesPastels
                arrow.tintColor = isLight ? .black : .white
                arrow.frame = CGRect(x: 8, y: 9, width: 9, height: 7)
                arrow.isUserInteractionEnabled = false
                dot.addSubview(arrow)
            }
            button.addTarget(self, action: #selector(pressedColor(_:)), for: .touchUpInside)
            let reorder = UILongPressGestureRecognizer(target: self, action: #selector(moveColor(_:)))
            reorder.minimumPressDuration = 0.45
            button.addGestureRecognizer(reorder)
            button.restingTransform = CGAffineTransform(rotationAngle: orientation)
            swatches.append(button)
            colorsScroll.addSubview(button)
        }
        if state.colors.count < 13 {
            let add = AccessoryButton(frame: .zero)
            add.tag = -1
            add.layer.cornerRadius = 10
            let plusCircle = UIView(frame: CGRect(x: 5, y: 5, width: 24, height: 24))
            plusCircle.isUserInteractionEnabled = false
            plusCircle.layer.cornerRadius = family == .tape ? 5 : 12
            plusCircle.layer.borderWidth = 1.3
            plusCircle.layer.borderColor = AppTheme.muted.cgColor
            let plus = UIImageView(image: UIImage(systemName: "plus", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
            plus.frame = CGRect(x: 5, y: 5, width: 14, height: 14)
            plus.tintColor = AppTheme.muted
            plusCircle.addSubview(plus)
            add.addSubview(plusCircle)
            add.accessibilityLabel = "Farbe hinzufügen"
            add.addTarget(self, action: #selector(pressedColor(_:)), for: .touchUpInside)
            swatches.append(add)
            colorsScroll.addSubview(add)
        }
        setNeedsLayout()
    }

    private func sizeGlyph(index: Int) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28))
        return renderer.image { _ in
            let ctx = UIGraphicsGetCurrentContext()!
            let color = PenPalette.color(state.colors[state.activeColor])
            ctx.setFillColor(color.cgColor)
            let mm = state.sizes[index]
            let fraction = CGFloat(mm / family.sizeRange.upperBound)
            let thickness = max(CGFloat(2), min(CGFloat(15), fraction * 14))
            let rect = CGRect(x: 3, y: 14 - thickness / 2, width: 22, height: thickness)
            if family == .marker { ctx.fillEllipse(in: rect) }
            else if family == .tape { ctx.fill(rect) }
            else {
                let path = UIBezierPath(roundedRect: rect, cornerRadius: thickness / 2)
                ctx.addPath(path.cgPath)
                ctx.fillPath()
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    @objc private func pressedFamily(_ button: AccessoryButton) {
        guard let family = familyButtons.first(where: { $0.1 === button })?.0 else { return }
        onFamily?(family, family == self.family, button)
    }
    @objc private func pressedSize(_ button: AccessoryButton) {
        onSize?(button.tag, button.tag == state.activeSize, button)
    }
    @objc private func pressedColor(_ button: AccessoryButton) {
        if button.tag < 0 { onAddColor?(button) }
        else { onColor?(button.tag, button.tag == state.activeColor, button) }
    }
    @objc private func moveColor(_ gesture: UILongPressGestureRecognizer) {
        guard let source = gesture.view as? AccessoryButton else { return }
        if gesture.state == .began {
            isReordering = true
            reorderIndex = source.tag
        } else if gesture.state == .changed, isReordering {
            let x = gesture.location(in: colorsScroll).x
            let target = min(state.colors.count - 1, max(0, Int(x / 37)))
            if target != reorderIndex {
                onReorder?(reorderIndex, target, source)
                reorderIndex = target
            }
        } else if [.ended, .cancelled, .failed].contains(gesture.state) {
            if isReordering { onReorderEnd?() }
            isReordering = false
        }
    }
}
