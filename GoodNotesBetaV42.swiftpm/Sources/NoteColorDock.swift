import UIKit

// Ten fixed swatches sampled from the supplied Mathematik screenshot. This
// prepared tool has no ink/palette/reorder workflow; only its choice persists.
final class NoteColorDock: UIView {
    static let colors = ["F2B2B4", "F6CFA4", "F6E789", "BCF2A0", "B8ECEA",
                         "D1E4FC", "E7D8FB", "F4CDE7", "E3E2DC", "FEFEFE"]
    var onSelect: ((Int) -> Void)?
    var selectedIndex: Int = {
        let value = UserDefaults.standard.integer(forKey: "goodnotes.noteColorIndex")
        return (0..<NoteColorDock.colors.count).contains(value) ? value : 0
    }() { didSet { updateSelection() } }
    private var swatches: [AccessoryButton] = []
    private let divider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        for index in Self.colors.indices {
            let button = AccessoryButton(frame: .zero)
            button.tag = index
            button.restingColor = PenPalette.color(Self.colors[index])
            button.pressedSurfaceColor = PenPalette.color(Self.colors[index])
            button.hoverSurfaceColor = PenPalette.color(Self.colors[index])
            button.layer.cornerRadius = 7
            button.layer.borderWidth = 1
            button.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
            button.accessibilityLabel = "Notizzettel-Farbe \(index + 1)"
            button.addTarget(self, action: #selector(chosen(_:)), for: .touchUpInside)
            swatches.append(button)
            addSubview(button)
        }
        divider.backgroundColor = AppTheme.border
        divider.isUserInteractionEnabled = false
        addSubview(divider)
        updateSelection()
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = min(1, bounds.width / 374)
        let size = 27 * scale
        let gap = 9 * scale
        let total = 10 * size + 9 * gap + 14 * scale
        var x = (bounds.width - total) / 2
        for index in swatches.indices {
            if index == 9 {
                divider.frame = CGRect(x: x - 7 * scale, y: 7,
                    width: 1, height: bounds.height - 14)
                x += 14 * scale
            }
            swatches[index].frame = CGRect(x: x, y: (bounds.height - size) / 2,
                                           width: size, height: size)
            x += size + gap
        }
    }
    private func updateSelection() {
        for (index, button) in swatches.enumerated() {
            button.layer.borderWidth = index == selectedIndex ? 2.2 : 1
            button.layer.borderColor = index == selectedIndex ?
                AppTheme.penSelection.cgColor : UIColor.black.withAlphaComponent(0.10).cgColor
        }
    }
    @objc private func chosen(_ button: AccessoryButton) {
        guard selectedIndex != button.tag else { return } // no palette on repeat
        selectedIndex = button.tag
        UserDefaults.standard.set(selectedIndex, forKey: "goodnotes.noteColorIndex")
        onSelect?(selectedIndex)
    }
    func hover(at location: CGPoint, active: Bool) {
        for button in swatches {
            let point = button.convert(location, from: self)
            button.isPencilHovered = active && button.bounds.contains(point)
        }
    }
}

// The type-picker previews share the actual laser's red outline/white core.
enum LaserTypeArtwork {
    static func image(point: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 42, height: 22)).image { image in
            let ctx = image.cgContext
            ctx.setLineCap(.round)
            if point {
                ctx.setFillColor(UIColor.systemRed.cgColor)
                ctx.fillEllipse(in: CGRect(x: 15, y: 5, width: 12, height: 12))
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in: CGRect(x: 17.5, y: 7.5, width: 7, height: 7))
            } else {
                let points = (0..<13).map { i in
                    CGPoint(x: CGFloat(i) * 3.2 + 2, y: 11 + sin(CGFloat(i) * 0.6) * 2)
                }
                ctx.setStrokeColor(UIColor.systemRed.cgColor)
                ctx.setLineWidth(9)
                ctx.addLines(between: points); ctx.strokePath()
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setLineWidth(4)
                ctx.addLines(between: points); ctx.strokePath()
            }
        }.withRenderingMode(.alwaysOriginal)
    }
}
