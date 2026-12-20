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
