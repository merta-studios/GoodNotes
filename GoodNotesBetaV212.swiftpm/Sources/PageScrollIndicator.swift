import UIKit

/// V200 (#18): Apple-style vertical scroll indicator for the multi-page document.
///
/// Why a custom view instead of `UIScrollView.showsVerticalScrollIndicator`:
/// the editor does **not** let UIKit's pan recognizer drive the scroll view (a hand-written
/// pan owns navigation so Apple Pencil and palm never fight over the paper). UIKit's native
/// indicator therefore never appears and can never be grabbed.
///
/// This view is a faithful Apple scrollbar:
/// • thin rounded capsule on the right edge, 5 pt idle / 9 pt while active,
/// • **zoom-adaptive length**: the thumb is exactly `visible / total`, so zooming in makes it
///   longer, zooming out makes it shorter,
/// • **draggable**: grabbing it and dragging scrolls the document 1:1 without fighting the
///   paper (the paper simply follows),
/// • fades out ~0.9 s after the last interaction, like the system indicator.
final class PageScrollIndicatorView: UIView {
    /// Called while the thumb is dragged. `progress` is 0…1 across the scrollable range.
    var onDragProgress: ((CGFloat) -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: (() -> Void)?

    private let thumb = UIView()
    private let track = UIView()
    private var thumbLength: CGFloat = 0
    private var travel: CGFloat = 0
    private var hideWork: DispatchWorkItem?
    private var dragStartThumbY: CGFloat = 0
    private var isDraggingThumb = false
    /// Hit area is deliberately wider than the visible capsule (Apple does the same).
    private let hitWidth: CGFloat = 30

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        autoresizingMask = []

        track.isUserInteractionEnabled = false
        track.backgroundColor = .clear
        addSubview(track)

        thumb.isUserInteractionEnabled = false
        thumb.layer.cornerCurve = .continuous
        thumb.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.34)
                : UIColor(white: 0.0, alpha: 0.28)
        }
        addSubview(thumb)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        // Only fingers grab a scrollbar; an Apple Pencil keeps drawing.
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(pan)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    // MARK: - Geometry

    /// The scrollable track in `superview` coordinates (the visible paper area).
    private var trackRect: CGRect {
        let w = hitWidth
        let x = bounds.width - w
        return CGRect(x: x, y: 0, width: w, height: bounds.height)
    }

    /// `visibleFraction` = visible height / total content height (0…1, clamped).
    /// `progress` = 0…1 position inside the legal offset range.
    func update(visibleFraction: CGFloat, progress: CGFloat) {
        let rect = trackRect
        let fraction = min(1.0, max(0.06, visibleFraction))
        let trackH = max(1, rect.height)
        thumbLength = max(38, round(trackH * fraction))
        travel = max(0, trackH - thumbLength)
        let p = min(1.0, max(0.0, progress))
        layout(rect: rect, thumbY: rect.minY + travel * p)
    }

    private func layout(rect: CGRect, thumbY: CGFloat) {
        let active = isDraggingThumb || alpha > 0.99
        let visibleX = rect.maxX - (active ? 9 : 5.5)
        thumb.frame = CGRect(x: visibleX, y: thumbY, width: active ? 9 : 5.5, height: thumbLength)
        thumb.layer.cornerRadius = (active ? 9 : 5.5) * 0.5
    }

    func flash(hideAfter delay: TimeInterval = 0.9) {
        hideWork?.cancel()
        guard !isDraggingThumb else { return }
        if alpha < 0.99 {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.alpha = 1
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isDraggingThumb else { return }
            UIView.animate(withDuration: 0.35) { self.alpha = 0 }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Never steal a Pencil touch, and stay invisible to touches outside the rail.
        if event?.allTouches?.contains(where: { $0.type == .pencil }) == true { return nil }
        guard alpha > 0.05, trackRect.insetBy(dx: -6, dy: -4).contains(point) else { return nil }
        let thumbHit = thumb.frame.insetBy(dx: -12, dy: -10)
        // Apple lets you jump to a spot by touching the rail, then drag.
        return thumbHit.contains(point) || trackRect.insetBy(dx: -6, dy: -4).contains(point) ? self : nil
    }

    // MARK: - Interaction

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began:
            flash(hideAfter: 2.5)
        default:
            break
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let rect = trackRect
        switch gesture.state {
        case .began:
            isDraggingThumb = true
            hideWork?.cancel()
            alpha = 1
            dragStartThumbY = thumb.frame.minY
            onDragBegan?()
            // A touch on the empty rail jumps the thumb there immediately (Apple behaviour).
            let y = gesture.location(in: self).y
            let insideThumb = thumb.frame.insetBy(dx: -12, dy: -10).contains(gesture.location(in: self))
            if !insideThumb {
                dragStartThumbY = min(max(rect.minY, y - thumbLength * 0.5), rect.minY + travel)
                emit(thumbY: dragStartThumbY)
            }
            layout(rect: rect, thumbY: dragStartThumbY)
        case .changed:
            let dy = gesture.translation(in: self).y
            let y = min(max(rect.minY, dragStartThumbY + dy), rect.minY + travel)
            layout(rect: rect, thumbY: y)
            emit(thumbY: y)
        case .ended, .cancelled, .failed:
            isDraggingThumb = false
            layout(rect: rect, thumbY: thumb.frame.minY)
            onDragEnded?()
            flash()
        default:
            break
        }
    }

    private func emit(thumbY: CGFloat) {
        guard travel > 0 else { return }
        let p = min(1.0, max(0.0, (thumbY - trackRect.minY) / travel))
        onDragProgress?(p)
    }
}
