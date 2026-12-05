import UIKit

// Ten fixed swatches sampled from the supplied Mathematik screenshot. This
// prepared tool has no ink/palette/reorder workflow; only its choice persists.
public final class NoteColorDock: UIView {
    public static let colors = ["F2B2B4", "F6CFA4", "F6E789", "BCF2A0", "B8ECEA",
                         "D1E4FC", "E7D8FB", "F4CDE7", "E3E2DC", "FEFEFE"]
    public var onSelect: ((Int, Bool) -> Void)?
    public var selectedIndex: Int = {
        let value = UserDefaults.standard.integer(forKey: "goodnotes.noteColorIndex")
        return (0..<NoteColorDock.colors.count).contains(value) ? value : 0
    }() { didSet { updateSelection() } }
    private var swatches: [PenSwatchButton] = []
    private let divider = UIView()

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        for index in Self.colors.indices {
            let button = PenSwatchButton(frame: .zero)
            button.tag = index
            button.restingColor = .clear
            button.highlightsSurface = false
            button.layer.cornerRadius = 10
            let dot = UIView(frame: CGRect(x: 7, y: 7, width: 20, height: 20))
            dot.isUserInteractionEnabled = false
            dot.backgroundColor = PenPalette.color(Self.colors[index])
            dot.layer.cornerRadius = 4
            dot.layer.borderWidth = 0.7
            dot.layer.borderColor = UIColor.black.withAlphaComponent(0.2).cgColor
            dot.layer.shadowColor = UIColor.black.cgColor
            dot.layer.shadowOffset = CGSize(width: 0, height: -1)
            dot.layer.shadowOpacity = 0.13
            dot.layer.shadowRadius = 1.5
            button.addSubview(dot)
            button.dot = dot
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
    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    public override func layoutSubviews() {
        super.layoutSubviews()
        let scale = min(1, bounds.width / 393)
        let size = 35 * scale
        let gap = 3 * scale
        let total = 10 * size + 9 * gap + 16 * scale
        var x = (bounds.width - total) / 2
        for index in swatches.indices {
            if index == 9 {
                divider.frame = CGRect(x: x + 5 * scale, y: 11,
                    width: 1, height: bounds.height - 22)
                x += 16 * scale
            }
            let button = swatches[index]
            button.frame = CGRect(x: x, y: (bounds.height - size) / 2,
                                  width: size, height: size)
            button.dot?.frame = CGRect(x: 7 * scale, y: 7 * scale,
                                       width: 20 * scale, height: 20 * scale)
            if let dot = button.dot {
                button.selectionRing.path = UIBezierPath(roundedRect:
                    dot.frame.insetBy(dx: -3 * scale, dy: -3 * scale),
                    cornerRadius: dot.layer.cornerRadius + 3 * scale).cgPath
            }
            x += size + gap
        }
    }
    private func updateSelection() {
        for (index, button) in swatches.enumerated() {
            button.isActiveSwatch = index == selectedIndex
        }
    }
    @objc private func chosen(_ button: AccessoryButton) {
        guard selectedIndex != button.tag else { return } // no palette on repeat
        selectedIndex = button.tag
        UserDefaults.standard.set(selectedIndex, forKey: "goodnotes.noteColorIndex")
        onSelect?(selectedIndex, button.wasPressedByPencil)
    }
    public func hover(at location: CGPoint, active: Bool) {
        for button in swatches {
            let point = button.convert(location, from: self)
            button.isPencilHovered = active && button.bounds.contains(point)
        }
    }
}

// The type-picker previews share the actual laser's red outline/white core.
public enum LaserTypeArtwork {
    public static func image(point: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 42, height: 22)).image { image in
            let ctx = image.cgContext
            ctx.setLineCap(.round)
            if point {
                ctx.setFillColor(UIColor.systemRed.cgColor)
                ctx.fillEllipse(in: CGRect(x: 15, y: 5, width: 12, height: 12))
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in: CGRect(x: 17.5, y: 7.5, width: 7, height: 7))
            } else {
                let points = (0..<11).map { i in
                    CGPoint(x: CGFloat(i) * 2.8 + 7, y: 11 + sin(CGFloat(i) * 0.6) * 2)
                }
                ctx.setStrokeColor(UIColor.systemRed.cgColor)
                ctx.setLineWidth(9)
                ctx.addLines(between: points); ctx.strokePath()
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setLineWidth(4)
                ctx.addLines(between: points); ctx.strokePath()
                // Fade the left end only; the right end remains fully bright.
                ctx.saveGState()
                ctx.setBlendMode(.destinationIn)
                let stops = [UIColor.white.withAlphaComponent(0.02).cgColor,
                             UIColor.white.cgColor] as CFArray
                if let mask = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: stops, locations: [0, 1]) {
                    ctx.drawLinearGradient(mask, start: CGPoint(x: 0, y: 11),
                        end: CGPoint(x: 39, y: 11), options: [])
                }
                ctx.restoreGState()
            }
        }.withRenderingMode(.alwaysOriginal)
    }
}
