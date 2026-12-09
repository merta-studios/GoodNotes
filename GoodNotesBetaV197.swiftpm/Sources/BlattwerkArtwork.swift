import UIKit

// Source geometry: Design/BlattwerkIcons/generate.py, SVG masters beside it.
// All PNG variants are bundled; there is no runtime rendering or network use.
enum BlattwerkArtwork {
    static func image(_ base: String, selected: Bool,
                      traits: UITraitCollection) -> UIImage? {
        let suffix = selected ? "Color" :
            (traits.userInterfaceStyle == .dark ? "White" : "Black")
        return UIImage(named: base + suffix, in: .module,
                       compatibleWith: traits)?.withRenderingMode(.alwaysOriginal)
    }

    static func fixed(_ name: String, traits: UITraitCollection) -> UIImage? {
        UIImage(named: name, in: .module,
                compatibleWith: traits)?.withRenderingMode(.alwaysOriginal)
    }
}

/// V197 (#23): The thin, angular Blattwerk chevron used for disclosure arrows.
///
/// SF Symbols' `chevron.down` has rounded caps and a soft joint, which visibly clashed with the
/// Blattwerk icon set (sharp, mitred, slightly wider than tall). This draws the same geometry the
/// icon masters use so Bar 1 tabs, the Move window and the templates list all share one arrow.
enum BlattwerkChevron {
    enum Direction {
        case down, up, left, right
    }

    /// Thin mitred cross matching the chevron weight (Bar 1 tab close buttons).
    static func closeCross(size: CGFloat,
                           lineWidth: CGFloat = 1.6,
                           color: UIColor = .white) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            let c = ctx.cgContext
            let inset = size * 0.22
            let path = UIBezierPath()
            path.move(to: CGPoint(x: inset, y: inset))
            path.addLine(to: CGPoint(x: size - inset, y: size - inset))
            path.move(to: CGPoint(x: size - inset, y: inset))
            path.addLine(to: CGPoint(x: inset, y: size - inset))
            path.lineWidth = lineWidth
            path.lineCapStyle = .butt
            color.setStroke()
            path.stroke()
            _ = c
        }.withRenderingMode(.alwaysOriginal)
    }

    /// - Parameters:
    ///   - size: side length of the square the arrow is drawn into.
    ///   - lineWidth: stroke thickness; ~1.5–1.8 pt matches the icon set at UI sizes.
    static func image(direction: Direction,
                      size: CGFloat,
                      lineWidth: CGFloat = 1.7,
                      color: UIColor = .white) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            let c = ctx.cgContext
            // Chevron occupies the middle ~58% so it optically matches SF Symbol padding.
            let span = size * 0.29
            let centre = CGPoint(x: size * 0.5, y: size * 0.5)
            let path = UIBezierPath()
            switch direction {
            case .down:
                path.move(to: CGPoint(x: centre.x - span, y: centre.y - span * 0.52))
                path.addLine(to: CGPoint(x: centre.x, y: centre.y + span * 0.52))
                path.addLine(to: CGPoint(x: centre.x + span, y: centre.y - span * 0.52))
            case .up:
                path.move(to: CGPoint(x: centre.x - span, y: centre.y + span * 0.52))
                path.addLine(to: CGPoint(x: centre.x, y: centre.y - span * 0.52))
                path.addLine(to: CGPoint(x: centre.x + span, y: centre.y + span * 0.52))
            case .left:
                path.move(to: CGPoint(x: centre.x + span * 0.52, y: centre.y - span))
                path.addLine(to: CGPoint(x: centre.x - span * 0.52, y: centre.y))
                path.addLine(to: CGPoint(x: centre.x + span * 0.52, y: centre.y + span))
            case .right:
                path.move(to: CGPoint(x: centre.x - span * 0.52, y: centre.y - span))
                path.addLine(to: CGPoint(x: centre.x + span * 0.52, y: centre.y))
                path.addLine(to: CGPoint(x: centre.x - span * 0.52, y: centre.y + span))
            }
            path.lineWidth = lineWidth
            // Mitred, flat-capped joint: the angular look of the icon masters.
            path.lineJoinStyle = .miter
            path.lineCapStyle = .butt
            path.miterLimit = 4
            color.setStroke()
            path.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }
}
