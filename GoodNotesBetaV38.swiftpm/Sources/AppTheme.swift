import UIKit

// Semantic surfaces follow the iPad appearance; the A5 sheet deliberately
// keeps its paper-white ink canvas independent of this palette.
enum AppTheme {
    static let surface = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.14, green: 0.17, blue: 0.16, alpha: 1) : .white
    }
    static let ink = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.94, green: 0.97, blue: 0.95, alpha: 1) :
            UIColor(red: 0.12, green: 0.29, blue: 0.21, alpha: 1)
    }
    static let muted = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.76, alpha: 1) : UIColor(white: 0.36, alpha: 1)
    }
    static let border = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.52, alpha: 0.72) :
            UIColor(white: 0.45, alpha: 0.65)
    }
    static let hover = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.31, alpha: 1) :
            UIColor(white: 0.89, alpha: 1)
    }
    // The same dark translucent paint in both appearances. Never substitute
    // a solid light gray in Dark Mode: the green bar remains visible through it.
    static let toolHover = UIColor(white: 0.05, alpha: 0.27)
    static let penSelection = UIColor(red: 0.36, green: 0.61, blue: 0.40, alpha: 1)
    static let pressed = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.43, alpha: 1) :
            UIColor(white: 0.62, alpha: 1)
    }
    static let selected = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.22, green: 0.43, blue: 0.32, alpha: 1) :
            UIColor(red: 0.14, green: 0.35, blue: 0.24, alpha: 1)
    }
    static let unavailableInk = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.69, alpha: 1) :
            UIColor(white: 0.57, alpha: 1)
    }
    static let modeRest = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.34, alpha: 0.58) :
            UIColor(white: 0.87, alpha: 0.53)
    }
    static let checkerWhite = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.29, alpha: 1) : .white
    }
    static let checkerGray = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.45, alpha: 1) :
            UIColor(white: 0.78, alpha: 1)
    }

    // UIKit does not guarantee Futura Demi on every iPadOS image. Prefer the
    // precise face, then another Futura face before the system fallback.
    static func futuraDemi(_ size: CGFloat) -> UIFont {
        UIFont(name: "Futura-Demi", size: size) ??
            UIFont(name: "Futura-Dem", size: size) ??
            UIFont(name: "Futura-Medium", size: size) ??
            UIFont.systemFont(ofSize: size, weight: .semibold)
    }
}

// Draw the green top bars above a moving dock, but leave their transparent
// areas click-through. The two toolbar buttons remain the only hit targets.
final class BarContainerView: UIView {
    weak var lassoButton: UIButton?
    weak var penButton: UIButton?
    weak var eraserButton: UIButton?
    var extraButtons: [UIButton] = []
    weak var preparedToolsScroll: UIScrollView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return nil }
        for button in ([lassoButton, penButton, eraserButton].compactMap({ $0 }) + extraButtons) where !button.isHidden {
            let local = button.convert(point, from: self)
            if button.bounds.contains(local) { return button.hitTest(local, with: event) }
        }
        if let scroll = preparedToolsScroll, !scroll.isHidden {
            let local = scroll.convert(point, from: self)
            if scroll.bounds.contains(local) { return scroll.hitTest(local, with: event) }
        }
        return nil
    }
}
