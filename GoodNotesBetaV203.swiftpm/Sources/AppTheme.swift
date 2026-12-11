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

    static func futuraMedium(_ size: CGFloat) -> UIFont {
        UIFont(name: "Futura-Medium", size: size) ??
            UIFont(name: "Futura-Demi", size: size) ??
            UIFont.systemFont(ofSize: size, weight: .medium)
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
    /// V102 (#14): Unified Bar 2 horizontal scroll view active in compact multitasking widths.
    weak var bar2ScrollView: UIScrollView?
    /// V170 (#16): Bar 1 horizontal scrolling tabs container behind Home.
    weak var bar1TabsScrollView: UIScrollView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return nil }
        if let bar2Scroll = bar2ScrollView, !bar2Scroll.isHidden, bar2Scroll.isScrollEnabled {
            // Check buttons OUTSIDE bar2Scroll (e.g. Bar 1 Home button) first, then Bar 1 tabs,
            // then let bar2Scroll clip and dispatch taps/scroll gestures cleanly inside its viewport.
            for button in extraButtons where !button.isHidden && !button.isDescendant(of: bar2Scroll) {
                let local = button.convert(point, from: self)
                if button.bounds.contains(local) { return button.hitTest(local, with: event) }
            }
            if let tabsScroll = bar1TabsScrollView, !tabsScroll.isHidden {
                let localTabs = tabsScroll.convert(point, from: self)
                if tabsScroll.bounds.contains(localTabs) {
                    return tabsScroll.hitTest(localTabs, with: event) ?? tabsScroll
                }
            }
            let localScroll = bar2Scroll.convert(point, from: self)
            if bar2Scroll.bounds.contains(localScroll) {
                return bar2Scroll.hitTest(localScroll, with: event)
            }
            return nil
        }
        for button in ([lassoButton, penButton, eraserButton].compactMap({ $0 }) + extraButtons) where !button.isHidden {
            let local = button.convert(point, from: self)
            if button.bounds.contains(local) { return button.hitTest(local, with: event) }
        }
        if let tabsScroll = bar1TabsScrollView, !tabsScroll.isHidden {
            let localTabs = tabsScroll.convert(point, from: self)
            if tabsScroll.bounds.contains(localTabs) {
                return tabsScroll.hitTest(localTabs, with: event) ?? tabsScroll
            }
        }
        if let scroll = preparedToolsScroll, !scroll.isHidden {
            let local = scroll.convert(point, from: self)
            if scroll.bounds.contains(local) { return scroll.hitTest(local, with: event) }
        }
        return nil
    }
}

/// V103 (#2/#3/#10/#12): ScrollView that allows drags starting on any `UIButton`/`AccessoryButton`
/// to smoothly cancel the button press and scroll, while preserving sliders, switches, and pickers.
final class ButtonScrollView: UIScrollView {
    /// V203 (#6): when `true`, EVERY drag that starts on a control cancels the control's
    /// press and scrolls instead (buttons keep their taps — cancellation only happens on
    /// movement). The pages grid needs this: in selection mode the whole card is covered
    /// by `SelectionCircleBadge` (a UIControl, not a UIButton), which the default path
    /// refuses to cancel — "im Auswahl-Modus kann man nicht scrollen wenn man auf einem
    /// Button zu ziehen beginnt".
    var alwaysCancelsControlTracking = false
    override func touchesShouldCancel(in view: UIView) -> Bool {
        if !alwaysCancelsControlTracking {
            if view is UISlider || view is UISwitch || view is UIPickerView || view is PencilSwitch {
                return false
            }
            if view is UIControl && !(view is UIButton) && String(describing: type(of: view)) != "Bar1TabControl" {
                return false
            }
        }
        return true
    }
}

/// V102 (#15) / V103 (#5): Touch-passthrough host for the unified white sticky Bar 3 in compact
/// multitasking. Its visual layer extends `barCornerRadius` below the flat baseline for outward
/// quarter-circle corners, so empty hits below `scrollView` pass transparently through, while
/// active downward history scrubbing on `scrubbingHistoryBar` stays interactive and unclipped.
final class CompactStickyBarView: UIView {
    weak var scrollView: UIScrollView?
    weak var scrubbingHistoryBar: UIView?
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return nil }
        if let hist = scrubbingHistoryBar, !hist.isHidden {
            let localHist = hist.convert(point, from: self)
            if hist.bounds.contains(localHist) {
                return hist.hitTest(localHist, with: event)
            }
        }
        guard let scroll = scrollView, !scroll.isHidden else { return nil }
        let local = scroll.convert(point, from: self)
        guard scroll.bounds.contains(local) else { return nil }
        return scroll.hitTest(local, with: event)
    }
}

extension AppTheme {
    /// V102 (#12): Visual document tab path glued onto Bar 2 with downward flared concave
    /// bottom corner fillets mirroring `outwardBarPath` and smooth convex top corners.
    static func documentTabPath(width: CGFloat, height: CGFloat,
                                topRadius: CGFloat, bottomRadius: CGFloat) -> UIBezierPath {
        let br = min(bottomRadius, height * 0.45, width * 0.18)
        let tr = min(topRadius, max(0, height - br), max(0, (width - 2 * br) * 0.45))
        let path = UIBezierPath()
        // Start at bottom-left flare tip on Bar 2's top edge
        path.move(to: CGPoint(x: 0, y: height))
        // Concave bottom-left quarter-circle flaring down & outward onto Bar 2
        path.addArc(withCenter: CGPoint(x: 0, y: height - br), radius: br,
                    startAngle: .pi / 2, endAngle: 0, clockwise: false)
        // Left vertical wall up to top-left corner
        path.addLine(to: CGPoint(x: br, y: tr))
        // Convex top-left rounded corner
        path.addArc(withCenter: CGPoint(x: br + tr, y: tr), radius: tr,
                    startAngle: .pi, endAngle: -.pi / 2, clockwise: true)
        // Top flat edge
        path.addLine(to: CGPoint(x: width - br - tr, y: 0))
        // Convex top-right rounded corner
        path.addArc(withCenter: CGPoint(x: width - br - tr, y: tr), radius: tr,
                    startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        // Right vertical wall down to bottom-right fillet
        path.addLine(to: CGPoint(x: width - br, y: height - br))
        // Concave bottom-right quarter-circle flaring down & outward onto Bar 2
        path.addArc(withCenter: CGPoint(x: width, y: height - br), radius: br,
                    startAngle: .pi, endAngle: .pi / 2, clockwise: false)
        path.close()
        return path
    }
}
