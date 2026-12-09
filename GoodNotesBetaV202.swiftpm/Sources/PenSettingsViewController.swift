import UIKit
import PencilKit

// Hosted in NotebookView's AccessoryBubble, anchored to its Bar-3 control.
// Every option is backed by PenSettingsStore; height follows its subtype.
final class PenSettingsViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    enum Section { case tool, size(Int) }
    private let family: PenFamily
    private let section: Section
    private let store: PenSettingsStore
    var onChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onRemoveTapes: (() -> Void)?
    var onRevealAllTapes: (() -> Void)?
    var onHideAllTapes: (() -> Void)?
    var onChooseKind: ((AccessoryButton) -> Void)?
    var hasTapes = false
    var hasCoveredTapes = false
    var hasRevealedTapes = false
    private var details = false
    private let header = UIView()
    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let back = GlassBackButton(frame: .zero)
    private let optionsButton = GlassBackButton(frame: .zero)
    private let pageWindow = UIView()
    private var scroll = BubbleScrollView()
    private var stack = UIStackView()
    private var contentHeight: CGFloat = 0
    private weak var previewView: PenWavePreview?
    private weak var revealAllTapesButton: RoundedActionButton?
    private weak var hideAllTapesButton: RoundedActionButton?
    private var adjustingSlider = false
    private var sliderRefreshTask: DispatchWorkItem?
    private lazy var optionFeedback: UISelectionFeedbackGenerator = {
        if #available(iOS 17.5, *) { return UISelectionFeedbackGenerator(view: view) }
        return UISelectionFeedbackGenerator()
    }()
    private func selectedOption(_ source: UIView? = nil, pencil: Bool = false) {
        if let source, let onInteraction {
            optionFeedback.selectionChanged()
            optionFeedback.prepare()
            onInteraction(source, pencil)
        } else { optionFeedback.selectionChanged(); optionFeedback.prepare() }
    }

    init(family: PenFamily, section: Section, store: PenSettingsStore) {
        self.family = family
        self.section = section
        self.store = store
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 352, height: 290)
    }
    required init?(coder: NSCoder) { fatalError("Use init(family:section:store:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear // Shared AccessoryBubble draws the sole surface.
        view.layer.cornerRadius = 22
        view.clipsToBounds = false // Let native Glass edges and the popover shadow breathe.
        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        header.backgroundColor = .clear
        view.addSubview(header)
        heading.font = AppTheme.futuraDemi(19)
        heading.textAlignment = .center
        heading.textColor = AppTheme.ink
        header.addSubview(heading)
        close.addTarget(self, action: #selector(closePanel), for: .touchUpInside)
        header.addSubview(close)
        back.addTarget(self, action: #selector(backPage), for: .touchUpInside)
        header.addSubview(back)
        optionsButton.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
        optionsButton.addTarget(self, action: #selector(showDetails), for: .touchUpInside)
        header.addSubview(optionsButton)
        scroll.alwaysBounceVertical = false
        scroll.isScrollEnabled = false
        scroll.delaysContentTouches = false
        scroll.canCancelContentTouches = true
        scroll.contentInsetAdjustmentBehavior = .never
        pageWindow.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 10
        scroll.addSubview(stack)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (panel: Self, _: UITraitCollection) in
            panel.rebuild()
        }
        rebuild()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        header.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 66)
        heading.frame = CGRect(x: 66, y: 15, width: view.bounds.width - 132, height: 38)
        back.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        optionsButton.frame = back.frame
        close.frame = CGRect(x: view.bounds.width - 64, y: 10, width: 50, height: 50)
        pageWindow.frame = CGRect(x: 10, y: 68, width: view.bounds.width - 20,
                                  height: max(0, view.bounds.height - 76))
        scroll.frame = pageWindow.bounds
        let totalHeight = contentHeight + CGFloat(max(0, stack.arrangedSubviews.count - 1)) * stack.spacing
        stack.frame = CGRect(x: 0, y: 0, width: scroll.bounds.width, height: totalHeight)
        scroll.contentSize = stack.bounds.size
        let needsScroll = totalHeight > scroll.bounds.height + 1
        scroll.isScrollEnabled = needsScroll
        scroll.alwaysBounceVertical = needsScroll
        if !needsScroll && scroll.contentOffset.y != 0 {
            scroll.contentOffset = .zero
        }
    }

    private func append(_ view: UIView, height: CGFloat) {
        view.frame = CGRect(x: 0, y: 0, width: max(1, preferredContentSize.width - 20), height: height)
        stack.addArrangedSubview(view)
        contentHeight += height
        view.heightAnchor.constraint(equalToConstant: height).isActive = true
    }
    private func title(_ text: String) {
        let label = UILabel()
        label.text = text
        label.font = AppTheme.futuraDemi(14)
        label.textColor = AppTheme.ink
        append(label, height: 24)
    }
    private func explanation(_ text: String) {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.font = AppTheme.futuraDemi(12)
        label.textColor = AppTheme.ink
        append(label, height: 64)
    }
    private func shortExplanation(_ text: String) {
        let label = UILabel()
        label.text = text
        label.font = AppTheme.futuraDemi(12)
        label.textColor = AppTheme.muted
        append(label, height: 26)
    }
    private func preview(_ options: PenFamilyOptions, sizeIndex: Int? = nil) {
        let preview = PenWavePreview()
        preview.family = family
        preview.kind = options.activeKind
        let swatch = options.colors[options.activeColor]
        // Separate the dynamic color provider from nested ternaries so the
        // iPad compiler type-checks each ink choice independently.
        if family == .pencil && swatch == "1D1B1C" {
            preview.color = UIColor { trait in
                if trait.userInterfaceStyle == .dark { return .white }
                return PenPalette.color(swatch)
            }
        } else if family == .pencil || family == .tape {
            preview.color = PenPalette.color(swatch)
        } else {
            preview.color = UIColor { trait in
                trait.userInterfaceStyle == .dark ? .white : .black
            }
        }
        preview.backgroundColor = .clear
        preview.widthMM = options.sizes[sizeIndex ?? options.activeSize]
        preview.pressure = options.subtype.pressure
        preview.sharpness = options.subtype.sharpness
        preview.rounding = options.subtype.rounding
        previewView = preview
        append(preview, height: family == .tape ? 76 : 112)
    }
    private func types(_ options: PenFamilyOptions) {
        let kinds: [(String, String, String)] = family == .main ? [
            ("fountain", "Füller", "BWFountain"),
            ("ballpoint", "Kugelschreiber", "BWBallpoint"),
            ("brush", "Pinsel", "BWBrush")] : [
            ("round", "Rund", "BWHighlighter"),
            ("rounded", "Abgerundet", "BWHighlighter")]
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        if family == .main { row.alignment = .center }
        for (kind, caption, image) in kinds {
            let button = AccessoryButton(frame: .zero)
            button.restingColor = AppTheme.modeRest
            button.selectedSurfaceColor = AppTheme.penSelection
            if family == .main {
                button.heightAnchor.constraint(equalTo: button.widthAnchor).isActive = true
            }
            button.isSelectedMode = options.activeKind == kind
            button.accessibilityLabel = caption
            let glyph = UIImageView(image: BlattwerkArtwork.fixed(image + "Color",
                traits: traitCollection))
            glyph.contentMode = .scaleAspectFit
            glyph.isUserInteractionEnabled = false
            glyph.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(glyph)
            let label = UILabel()
            label.text = caption
            label.font = AppTheme.futuraDemi(16)
            label.textAlignment = .center
            label.textColor = options.activeKind == kind ? .white : AppTheme.ink
            label.adjustsFontSizeToFitWidth = true
            label.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(label)
            NSLayoutConstraint.activate([
                glyph.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                glyph.topAnchor.constraint(equalTo: button.topAnchor, constant: family == .main ? 12 : 15),
                glyph.widthAnchor.constraint(equalToConstant: family == .main ? 48 : 58),
                glyph.heightAnchor.constraint(equalToConstant: family == .main ? 48 : 58),
                label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
                label.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -14)
            ])
            button.addAction(UIAction { [weak self, weak row] _ in
                guard let self, let row else { return }
                guard self.store.options(self.family).activeKind != kind else { return }
                self.onChooseKind?(button) // Already requests Pencil/finger feedback in NotebookView.
                // Match the eraser type: animate the selected green card at
                // touch-up, before the lower settings fade/height transition.
                for card in row.arrangedSubviews.compactMap({ $0 as? AccessoryButton }) {
                    card.isSelectedMode = card === button
                    if let text = card.subviews.compactMap({ $0 as? UILabel }).first {
                        text.textColor = card.isSelectedMode ? .white : AppTheme.ink
                    }
                }
                let oldKind = self.store.options(self.family).activeKind
                let order = self.family == .main ? ["fountain", "ballpoint", "brush"] : ["round", "rounded"]
                let oldIndex = order.firstIndex(of: oldKind) ?? 0
                let newIndex = order.firstIndex(of: kind) ?? 0
                // Commit on touch-up: the on-paper fountain hover must show
                // the newly equipped nib NOW, not after the window fade.
                self.store.edit(self.family) { $0.activeKind = kind }
                self.onChange?()
                self.transitionNib(forward: newIndex >= oldIndex) {}
            }, for: .touchUpInside)
            row.addArrangedSubview(button)
        }
        append(row, height: 112)
    }
    private func patternImage(_ pattern: PenLinePattern, selected: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 60, height: 28)).image { image in
            let ctx = image.cgContext
            ctx.setStrokeColor((selected ? UIColor.white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }).resolvedColor(with: traitCollection).cgColor)
            ctx.setLineWidth(3.2)
            ctx.setLineCap(.round)
            if pattern == .dashed { ctx.setLineDash(phase: 0, lengths: [11, 7]) }
            if pattern == .dotted { ctx.setLineDash(phase: 0, lengths: [0.1, 8]) }
            ctx.move(to: CGPoint(x: 5, y: 14))
            ctx.addLine(to: CGPoint(x: 55, y: 14))
            ctx.strokePath()
        }
    }
    private func patternCards(_ selected: PenLinePattern, at index: Int) {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        for pattern in PenLinePattern.allCases {
            let button = AccessoryButton(frame: .zero)
            button.restingColor = AppTheme.modeRest
            button.selectedSurfaceColor = AppTheme.penSelection
            button.isSelectedMode = selected == pattern
            button.accessibilityLabel = pattern.title
            let icon = UIImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.contentMode = .scaleAspectFit
            icon.image = patternImage(pattern, selected: selected == pattern)
            button.addSubview(icon)
            let label = UILabel()
            label.translatesAutoresizingMaskIntoConstraints = false
            label.text = pattern.title
            label.font = AppTheme.futuraDemi(10)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.textColor = selected == pattern ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            button.addSubview(label)
            NSLayoutConstraint.activate([
                icon.topAnchor.constraint(equalTo: button.topAnchor, constant: 10),
                icon.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                icon.widthAnchor.constraint(equalToConstant: 60),
                icon.heightAnchor.constraint(equalToConstant: 28),
                label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 3),
                label.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -3),
                label.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -12)
            ])
            button.addAction(UIAction { [weak self, weak row] _ in
                guard let self, let row else { return }
                guard self.store.options(self.family).patterns[index] != pattern else { return }
                self.selectedOption(button, pencil: button.wasPressedByPencil)
                self.store.edit(self.family) { $0.patterns[index] = pattern }
                for (cardIndex, card) in row.arrangedSubviews.enumerated() {
                    guard let card = card as? AccessoryButton else { continue }
                    let option = PenLinePattern.allCases[cardIndex]
                    card.isSelectedMode = option == pattern
                    if let label = card.subviews.compactMap({ $0 as? UILabel }).first {
                        label.textColor = card.isSelectedMode ? .white : AppTheme.ink
                    }
                    if let icon = card.subviews.compactMap({ $0 as? UIImageView }).first {
                        icon.image = self.patternImage(option, selected: card.isSelectedMode)
                    }
                }
                self.onChange?() // Update the Bar-3 thickness preview immediately.
            }, for: .touchUpInside)
            row.addArrangedSubview(button)
        }
        append(row, height: 84)
    }

    private func slider(_ label: String, value: Double, range: ClosedRange<Double>,
                        steps: Int = 0, enabled: Bool = true,
                        action: @escaping (Double) -> Void) {
        let row = UIView()
        row.alpha = enabled ? 1 : 0.42
        let caption = UILabel(frame: CGRect(x: 6, y: 0, width: 314, height: 25))
        func updateCaption(_ value: Double) {
            let measurement: String
            if label == "Druckempfindlichkeit" {
                measurement = ["Minimal", "25%", "50%", "75%", "Maximal"][max(0, min(4, Int(value)))]
            }
            else if label == "Rundung der Spitze" {
                measurement = ["Rund", "33%", "66%", "Breit"][max(0, min(3, Int(value)))]
            }
            else if label == "Schärfe der Spitze" {
                let index = max(0, min(4, Int(value / 25)))
                measurement = ["Stumpf", "25%", "50%", "75%", "Scharf"][index]
            }
            else if range.upperBound == 100 { measurement = "\(Int(value))%" }
            else { measurement = String(format: "%.2f mm", value) }
            caption.text = label + "  " + measurement
        }
        updateCaption(value)
        caption.font = AppTheme.futuraDemi(14)
        caption.textColor = AppTheme.ink
        row.addSubview(caption)
        let control: UIControl
        let currentValue: () -> Float
        if label == "Stärke des Stiftes" {
            let thickness = PenThicknessSlider(frame: CGRect(x: 6, y: 43,
                width: 314, height: 102))
            thickness.minimumValue = Float(range.lowerBound)
            thickness.maximumValue = Float(range.upperBound)
            thickness.value = Float(value)
            // V187 (#20): Show mm beside "Stärke des Stiftes" at rest; hide mm while dragging.
            thickness.onDraggingChanged = { [weak thickness] isDragging in
                guard let thickness else { return }
                if isDragging {
                    caption.text = label
                } else {
                    caption.text = String(format: "%@  %.2f mm", label, Double(thickness.value))
                }
            }
            control = thickness
            currentValue = { thickness.value }
        } else {
            let system = FeedbackSlider(frame: CGRect(x: 6, y: 28, width: 314, height: 29))
            system.minimumValue = Float(range.lowerBound)
            system.maximumValue = Float(range.upperBound)
            system.value = Float(value)
            system.minimumTrackTintColor = .systemGray
            system.maximumTrackTintColor = .systemGray4
            control = system
            currentValue = { system.value }
            if steps > 0 && steps <= 10 {
                let trackStartX: CGFloat = system.frame.minX + 15
                let trackSpan: CGFloat = system.frame.width - 30
                for tick in 0...steps {
                    let mark = UIView(frame: CGRect(
                        x: trackStartX + CGFloat(tick) * trackSpan / CGFloat(steps) - 0.75,
                        y: 54, width: 1.5, height: 9))
                    mark.backgroundColor = .systemGray2
                    mark.layer.cornerRadius = 0.75
                    row.addSubview(mark)
                }
            }
        }
        control.isEnabled = enabled
        control.accessibilityLabel = label
        let feedback: UISelectionFeedbackGenerator
        if #available(iOS 17.5, *) { feedback = UISelectionFeedbackGenerator(view: view) }
        else { feedback = UISelectionFeedbackGenerator() }
        var lastValue = value
        var lastFeedbackValue = value
        var skipInitialValueFeedback = false
        feedback.prepare()
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self, let control else { return }
            skipInitialValueFeedback = true
            lastFeedbackValue = Double(currentValue())
            let pencil: Bool
            if let thickness = control as? PenThicknessSlider {
                pencil = thickness.wasPressedByPencil
            } else if let slider = control as? FeedbackSlider {
                pencil = slider.wasPressedByPencil
            } else {
                pencil = false
            }
            self.onInteraction?(control, pencil)
        }, for: .touchDown)
        control.addAction(UIAction { [weak self] _ in
            let raw = Double(currentValue())
            let result: Double
            if steps > 0 {
                let stepCount: Double = Double(steps)
                let scaled: Double = raw * stepCount / range.upperBound
                result = scaled.rounded() * range.upperBound / stepCount
            } else {
                result = raw
            }
            if skipInitialValueFeedback {
                skipInitialValueFeedback = false
                lastFeedbackValue = result
            } else if (steps > 0 && result != lastValue) ||
                      (steps == 0 && abs(result - lastFeedbackValue) >= 0.05) {
                let pencil: Bool
                if let thickness = control as? PenThicknessSlider {
                    pencil = thickness.wasPressedByPencil
                } else if let slider = control as? FeedbackSlider {
                    pencil = slider.wasPressedByPencil
                } else {
                    pencil = false
                }
                if pencil { self?.onInteraction?(control, true) }
                else { feedback.selectionChanged(); feedback.prepare() }
                lastFeedbackValue = result
            }
            lastValue = result
            self?.adjustingSlider = true
            action(result)
            if let thickness = control as? PenThicknessSlider, thickness.isDraggingThumb {
                caption.text = label
            } else {
                updateCaption(result)
            }
            self?.sliderRefreshTask?.cancel()
            let task = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.adjustingSlider = false
                self.onChange?()
            }
            self?.sliderRefreshTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: task)
        }, for: .valueChanged)
        row.addSubview(control)
        append(row, height: label == "Stärke des Stiftes" ? 151 : 62)
    }
    private func toggle(_ label: String, enabled: Bool = true, value: Bool,
                        action: @escaping (Bool) -> Void) {
        let row = UIView()
        row.backgroundColor = AppTheme.modeRest
        row.layer.cornerRadius = 22
        row.layer.cornerCurve = .continuous
        row.alpha = enabled ? 1 : 0.45
        let caption = UILabel(frame: CGRect(x: 17, y: 8, width: 224, height: 34))
        caption.font = AppTheme.futuraDemi(15)
        caption.text = label
        caption.textColor = AppTheme.ink
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.8
        row.addSubview(caption)
        let control = PencilSwitch(frame: CGRect(x: 254, y: 8, width: 58, height: 34))
        control.isOn = value
        control.isEnabled = enabled
        control.accessibilityLabel = label
        control.addAction(UIAction { [weak self] _ in
            // Emit feedback while the control still belongs to the window;
            // edit() may rebuild the page and detach the switch immediately.
            self?.selectedOption(control, pencil: control.wasPressedByPencil)
            action(control.isOn)
        }, for: .valueChanged)
        row.addSubview(control)
        append(row, height: 50)
    }
    private func actionRow(_ title: String, chevron: Bool = false, enabled: Bool = true,
                           destructive: Bool = false, action: @escaping () -> Void) {
        let button = RoundedActionButton(frame: .zero)
        button.usesFullPillCorners = false
        button.customCornerRadius = 22
        button.setLabel(title, destructive: destructive && enabled)
        button.showsArrow = chevron
        button.arrowTintColor = AppTheme.muted
        button.isEnabled = enabled
        button.alpha = enabled ? 1 : 0.42
        button.addAction(UIAction { [weak self] _ in
            self?.selectedOption(button, pencil: button.wasPressedByPencil)
            action()
        }, for: .touchUpInside)
        append(button, height: 50)
    }

    @discardableResult
    private func groupedActionRows(_ items: [(title: String, enabled: Bool,
                                              destructive: Bool, action: () -> Void)]) -> [RoundedActionButton] {
        guard !items.isEmpty else { return [] }
        let rowHeight: CGFloat = 50
        let container = UIView()
        container.backgroundColor = .clear
        var createdButtons: [RoundedActionButton] = []
        for (idx, item) in items.enumerated() {
            let button = RoundedActionButton(frame: .zero)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.usesFullPillCorners = false
            button.customCornerRadius = 22
            button.arrowTintColor = AppTheme.muted
            if items.count == 1 {
                button.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                              .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else if idx == 0 {
                button.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if idx == items.count - 1 {
                button.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                button.layer.maskedCorners = []
            }
            button.setLabel(item.title, destructive: item.destructive)
            button.isEnabled = item.enabled
            button.alpha = item.enabled ? 1 : 0.42
            button.addAction(UIAction { [weak self] _ in
                self?.selectedOption(button, pencil: button.wasPressedByPencil)
                item.action()
            }, for: .touchUpInside)
            container.addSubview(button)
            createdButtons.append(button)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                button.topAnchor.constraint(equalTo: container.topAnchor,
                                            constant: CGFloat(idx) * rowHeight),
                button.heightAnchor.constraint(equalToConstant: rowHeight)
            ])
            if idx > 0 {
                let separator = UIView()
                separator.translatesAutoresizingMaskIntoConstraints = false
                separator.backgroundColor = AppTheme.border
                container.addSubview(separator)
                NSLayoutConstraint.activate([
                    separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    separator.topAnchor.constraint(equalTo: container.topAnchor,
                                                   constant: CGFloat(idx) * rowHeight),
                    separator.heightAnchor.constraint(equalToConstant: 1)
                ])
            }
        }
        append(container, height: CGFloat(items.count) * rowHeight)
        return createdButtons
    }
    private func edit(_ change: (inout PenFamilyOptions) -> Void) {
        store.edit(family, change)
        if adjustingSlider {
            let options = store.options(family)
            let index: Int
            switch section {
            case .tool: index = options.activeSize
            case .size(let selected): index = selected
            }
            previewView?.widthMM = options.sizes[index]
            previewView?.pressure = options.subtype.pressure
            previewView?.sharpness = options.subtype.sharpness
            previewView?.rounding = options.subtype.rounding
            onChange?() // The dock's size glyph refreshes immediately on every drag.
            if details { refreshDetailControls() }
        } else {
            onChange?()
            if details { refreshDetailControls() }
            else { rebuild() }
        }
    }

    // Preserve each settings row and the scroll position while toggling. Only
    // enabled states change; rebuilding the stack made options jump to the top.
    private func refreshDetailControls() {
        let options = store.options(family)
        for row in stack.arrangedSubviews {
            for subview in row.subviews {
                if let control = subview as? PencilSwitch {
                    let label = control.accessibilityLabel ?? ""
                    let enabled = label != "An anderen Formen ausrichten" || options.drawAndHold
                    let fillEnabled = label != "Ausfüllen" || options.drawAndHold
                    control.isEnabled = enabled && fillEnabled
                    switch label {
                    case "Zeichnen und Halten": control.isOn = options.drawAndHold
                    case "An anderen Formen ausrichten": control.isOn = options.alignShapes
                    case "Ausfüllen": control.isOn = options.fill
                    case "Stärke nach Geschwindigkeit anpassen",
                         "Stärke nach Geschwindigkeit einstellen":
                        control.isOn = options.subtype.speedPressure
                    case "Auf Stiftdrehung reagieren":
                        control.isEnabled = options.subtype.rounding > 0
                        control.isOn = options.subtype.fountainRotation
                    default: break
                    }
                    if label == "An anderen Formen ausrichten" || label == "Ausfüllen" {
                        row.alpha = control.isEnabled ? 1 : 0.45
                    }
                } else if let control = subview as? FeedbackSlider,
                          control.accessibilityLabel == "Deckkraft" {
                    control.isEnabled = options.drawAndHold && options.fill
                    row.alpha = control.isEnabled ? 1 : 0.42
                    control.value = Float(options.fillOpacity * 10)
                    if let caption = row.subviews.compactMap({ $0 as? UILabel }).first {
                        caption.text = "Deckkraft  \(options.fillOpacity * 10)%"
                    }
                }
            }
        }
    }
    private func confirm(_ title: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: "Das kann nicht rückgängig gemacht werden!",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { [weak self] _ in
            self?.selectedOption()
            action()
        })
        present(alert, animated: true)
    }
    private func rebuild() {
        guard isViewLoaded else { return }
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        contentHeight = 0
        let options = store.options(family)
        let sizing: Int?
        if case .size(let index) = section { sizing = index } else { sizing = nil }
        let toolTitle: String
        switch options.activeKind {
        case "fountain": toolTitle = "Füller"
        case "brush": toolTitle = "Pinsel"
        default: toolTitle = "Kugelschreiber"
        }
        heading.text = sizing == nil ? (details ? "Einstellungen" :
            family == .main ? toolTitle : family.title) :
            (details ? "Einstellungen" : "Stricheinstellungen")
        back.isHidden = !details
        optionsButton.isHidden = details || sizing == nil
        if let index = sizing {
            if details {
                let currentAtDefault =
                    abs(options.sizes[index] - family.initialSizes[index]) < 0.001 &&
                    options.patterns[index] == .solid
                let allStrokesAtDefaults = (0..<min(options.sizes.count, family.initialSizes.count)).allSatisfy { slot in
                    abs(options.sizes[slot] - family.initialSizes[slot]) < 0.001 &&
                    options.patterns[slot] == .solid
                }
                groupedActionRows([
                    (title: "Strich zurücksetzen", enabled: !currentAtDefault, destructive: true, action: { [weak self] in
                        guard let self else { return }
                        self.confirm("Strich zurücksetzen") {
                            self.edit { o in
                                o.sizes[index] = self.family.initialSizes[index]
                                o.patterns[index] = .solid
                            }
                            self.rebuild()
                        }
                    }),
                    (title: "Alle Striche zurücksetzen", enabled: !allStrokesAtDefaults, destructive: true, action: { [weak self] in
                        guard let self else { return }
                        self.confirm("Alle Striche zurücksetzen") {
                            self.edit { o in
                                for slot in 0..<min(o.sizes.count, self.family.initialSizes.count) {
                                    o.sizes[slot] = self.family.initialSizes[slot]
                                    o.patterns[slot] = .solid
                                }
                            }
                            self.rebuild()
                        }
                    })
                ])
            } else {
                if family == .main || family == .shape {
                    patternCards(options.patterns[index], at: index)
                }
                if family == .pencil { preview(options, sizeIndex: index) }
                slider("Stärke des Stiftes", value: options.sizes[index], range: family.sizeRange) { [weak self] mm in
                    self?.edit { $0.sizes[index] = (mm * 20).rounded() / 20 }
                }
            }
        } else if details {
            if family == .main && options.activeKind == "ballpoint" {
                toggle("Zeichnen und Halten", value: options.drawAndHold) { [weak self] on in
                    self?.edit { $0.setHold(on) }
                }
                toggle("An anderen Formen ausrichten", enabled: options.drawAndHold,
                       value: options.alignShapes) { [weak self] on in self?.edit { $0.alignShapes = on } }
                fillControls(options)
                resetRow()
            } else { detailOptions(options) }
        } else {
            if family == .main || family == .marker || family == .pencil || family == .tape { preview(options) }
            if family == .main || family == .marker { types(options) }
            buildNibOptions(options)
        }
        // Popover height changes as the nib mode changes; long pages scroll.
        let total = contentHeight + CGFloat(max(0, stack.arrangedSubviews.count - 1)) * stack.spacing
        // pageWindow starts at 68; its bottom inset is 8. Nothing else is
        // reserved below the final option row. Long pages scroll internally.
        preferredContentSize = CGSize(width: 352, height: min(700, total + 76))
        view.setNeedsLayout()
        onBubbleSizeChange?()
    }
    private func buildNibOptions(_ options: PenFamilyOptions) {
            let settings = options.subtype
            if family == .main && options.activeKind == "fountain" {
                slider("Schärfe der Spitze", value: Double(settings.sharpness), range: 0...100,
                       steps: 4) { [weak self] v in self?.edit { $0.updateSubtype { $0.sharpness = Int(v) } } }
                slider("Druckempfindlichkeit", value: Double(settings.pressure), range: 0...4,
                       steps: 4) { [weak self] v in self?.edit { $0.updateSubtype { $0.pressure = Int(v) } } }
                explanation("Dieses Feature funktioniert nur, wenn du einen Apple Pencil besitzt. Ist es ein Apple Pencil USB-C, funktioniert dieses Feature als Ausnahme leider nicht.")
                slider("Rundung der Spitze", value: Double(settings.rounding), range: 0...3,
                       steps: 3) { [weak self] v in self?.edit { $0.updateSubtype { $0.rounding = Int(v) } } }
            } else if (family == .main && options.activeKind == "brush") {
                slider("Druckempfindlichkeit", value: Double(settings.pressure), range: 0...4,
                       steps: 4) { [weak self] v in self?.edit { $0.updateSubtype { $0.pressure = Int(v) } } }
                explanation("Dieses Feature funktioniert nur, wenn du einen Apple Pencil besitzt. Ist es ein Apple Pencil USB-C, funktioniert dieses Feature als Ausnahme leider nicht.")
            }
            if family == .main || family == .marker {
                slider("Stiftstabilisierung", value: Double(settings.stabilization), range: 0...100,
                       steps: 100) { [weak self] v in
                    self?.edit { $0.updateSubtype { $0.stabilization = Int(v) } }
                }
            }
            title("Einstellungen")
            actionRow("Einstellungen", chevron: true) { [weak self] in
                self?.transitionPage(to: true)
            }
    }
    private func separatorLine() {
        let holder = UIView()
        holder.backgroundColor = .clear
        let line = UIView()
        line.backgroundColor = AppTheme.border
        line.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 4),
            line.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -4),
            line.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 1)
        ])
        append(holder, height: 6)
    }

    private func detailOptions(_ options: PenFamilyOptions) {
        if family == .main && options.activeKind == "brush" {
            // V174: Brush speed-based width toggle (fixed balanced curve; slider removed).
            separatorLine()
            toggle("Stärke nach Geschwindigkeit anpassen",
                   value: options.subtype.speedPressure) { [weak self] on in
                self?.edit { $0.updateSubtype { $0.speedPressure = on } }
            }
            separatorLine()
            toggle("Zeichnen und Halten", value: options.drawAndHold) { [weak self] on in
                self?.edit { $0.setHold(on) }
            }
            toggle("An anderen Formen ausrichten", enabled: options.drawAndHold,
                   value: options.alignShapes) { [weak self] on in self?.edit { $0.alignShapes = on } }
            fillControls(options)
            resetRow()
        } else if family == .main && options.activeKind == "fountain" {
            toggle("Auf Stiftdrehung reagieren", enabled: options.subtype.rounding > 0,
                   value: options.subtype.fountainRotation) { [weak self] on in
                self?.edit { $0.updateSubtype { $0.fountainRotation = on } }
            }
            shortExplanation("Nur mit kompatiblem Apple Pencil Pro")
            // V174: Fountain speed-based width toggle (fixed balanced curve; slider removed).
            separatorLine()
            toggle("Stärke nach Geschwindigkeit anpassen",
                   value: options.subtype.speedPressure) { [weak self] on in
                self?.edit { $0.updateSubtype { $0.speedPressure = on } }
            }
            separatorLine()
            toggle("Zeichnen und Halten", value: options.drawAndHold) { [weak self] on in
                self?.edit { $0.setHold(on) }
            }
            toggle("An anderen Formen ausrichten", enabled: options.drawAndHold,
                   value: options.alignShapes) { [weak self] on in self?.edit { $0.alignShapes = on } }
            fillControls(options)
            resetRow()
        } else if family == .marker {
            if options.activeKind == "rounded" {
                toggle("Auf Pencil-Drehung reagieren", value: options.reactToRotation) { [weak self] on in
                    self?.edit { $0.reactToRotation = on }
                }
            }
            toggle("Gerade Linie zeichnen", value: options.straightLine) { [weak self] on in
                self?.edit { $0.straightLine = on }
            }
            toggle("Zeichnen und Halten", value: options.drawAndHold) { [weak self] on in
                self?.edit { $0.setHold(on) }
            }
            // V188 (#4): Highlighter never aligns/snaps to other highlighters or shapes;
            // expose only Draw & Hold and the simple Ausfüllen On/Off switch.
            toggle("Ausfüllen", enabled: options.drawAndHold,
                   value: options.fill) { [weak self] on in
                self?.edit {
                    $0.fill = on
                    if on && $0.fillOpacity <= 0 { $0.fillOpacity = 100 }
                }
            }
            resetRow()
        } else if family == .pencil {
            title("Apple Pencil Features")
            explanation("Diese Features sind nur verfügbar, wenn du einen Apple Pencil besitzt. Aufdrücken funktioniert als Ausnahme beim Apple Pencil USB-C nicht.")
            toggle("Auf Aufdrücken reagieren", value: options.pencilPressure) { [weak self] on in
                self?.edit { $0.pencilPressure = on }
            }
            toggle("Mit Stiftneigung schraffieren", value: options.pencilTilt) { [weak self] on in
                self?.edit { $0.pencilTilt = on }
            }
            resetRow()
        } else if family == .tape {
            toggle("Gerades Tape", value: options.straightTape) { [weak self] on in
                self?.edit { $0.straightTape = on }
            }
            toggle("Auf Stiftdrehung reagieren", value: options.reactToRotation) { [weak self] on in
                self?.edit { $0.reactToRotation = on }
            }
            title("Nur mit kompatiblem Apple Pencil Pro")
            actionRow("Alle Tapes entfernen", enabled: hasTapes, destructive: true) { [weak self] in
                self?.confirm("Alle Tapes entfernen") { self?.onRemoveTapes?() }
            }
            let tapeButtons = groupedActionRows([
                (title: "Alle Tapes aufdecken", enabled: hasCoveredTapes, destructive: false, action: { [weak self] in
                    guard let self else { return }
                    self.onRevealAllTapes?()
                    self.hasCoveredTapes = false
                    self.hasRevealedTapes = self.hasTapes
                    // Update enabled state in-place to avoid any re-layout slide animation.
                    self.revealAllTapesButton?.isEnabled = false
                    self.revealAllTapesButton?.alpha = 0.42
                    self.hideAllTapesButton?.isEnabled = self.hasRevealedTapes
                    self.hideAllTapesButton?.alpha = self.hasRevealedTapes ? 1 : 0.42
                }),
                (title: "Alle Tapes zudecken", enabled: hasRevealedTapes, destructive: false, action: { [weak self] in
                    guard let self else { return }
                    self.onHideAllTapes?()
                    self.hasRevealedTapes = false
                    self.hasCoveredTapes = self.hasTapes
                    self.revealAllTapesButton?.isEnabled = self.hasCoveredTapes
                    self.revealAllTapesButton?.alpha = self.hasCoveredTapes ? 1 : 0.42
                    self.hideAllTapesButton?.isEnabled = false
                    self.hideAllTapesButton?.alpha = 0.42
                })
            ])
            revealAllTapesButton = tapeButtons.first
            hideAllTapesButton = tapeButtons.count > 1 ? tapeButtons[1] : nil
            resetRow()
        } else {
            toggle("An anderen Formen ausrichten", value: options.alignShapes) { [weak self] on in
                self?.edit { $0.alignShapes = on }
            }
            fillControls(options)
            resetRow()
        }
    }

    private func fillControls(_ options: PenFamilyOptions) {
        toggle("Ausfüllen", enabled: options.drawAndHold, value: options.fill) { [weak self] on in
            self?.edit { $0.setFill(on) }
        }
        slider("Deckkraft", value: Double(options.fillOpacity) * 10, range: 0...100,
               steps: 10, enabled: options.drawAndHold && options.fill) { [weak self] v in
            self?.edit { $0.setFillOpacity(Int(v / 10)) }
        }
    }
    private func resetRow() {
        actionRow("\(family.title) Einstellungen zurücksetzen", destructive: true) { [weak self] in
            guard let self else { return }
            self.confirm("\(self.family.title) Einstellungen zurücksetzen") {
                self.store.reset(self.family)
                self.onChange?()
                self.rebuild()
            }
        }
    }
    @objc private func closePanel() {
        onInteraction?(close, close.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
    // Changing a nib never moves the preview, title, glass buttons or type
    // cards. Fade ONLY the option rows out to the surface color, resize the
    // popover, then fade in the new rows below the stationary cards.
    private func transitionNib(forward: Bool, _ change: @escaping () -> Void) {
        view.layoutIfNeeded()
        let fixedCount = min(2, stack.arrangedSubviews.count)
        let oldRows = Array(stack.arrangedSubviews.dropFirst(fixedCount))
        let offset = scroll.contentOffset
        view.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.13, delay: 0, options: [.beginFromCurrentState]) {
            oldRows.forEach { $0.alpha = 0 }
        } completion: { _ in
            change()
            // Keep the SAME scroll view, preview and type cards throughout.
            // Replacing the whole scroll hierarchy reintroduced its rows at
            // offset zero, visibly sliding down from the top on every change.
            for row in oldRows {
                self.stack.removeArrangedSubview(row)
                row.removeFromSuperview()
            }
            self.contentHeight = self.stack.arrangedSubviews.reduce(0) { $0 + $1.bounds.height }
            let options = self.store.options(self.family)
            self.heading.text = self.family == .main ?
                (options.activeKind == "fountain" ? "Füller" :
                 options.activeKind == "brush" ? "Pinsel" : "Kugelschreiber") : self.family.title
            self.previewView?.kind = options.activeKind
            self.buildNibOptions(options)
            let rows = Array(self.stack.arrangedSubviews.dropFirst(fixedCount))
            rows.forEach { $0.alpha = 0 }
            let total = self.contentHeight + CGFloat(max(0, self.stack.arrangedSubviews.count - 1)) * self.stack.spacing
            self.preferredContentSize = CGSize(width: 352, height: min(700, total + 76))
            self.view.setNeedsLayout()
            self.onBubbleSizeChange?()
            self.view.layoutIfNeeded()
            self.scroll.contentOffset = CGPoint(x: 0, y: min(offset.y,
                max(0, self.scroll.contentSize.height - self.scroll.bounds.height)))
            // The shell finishes its 0.24s size animation while the new rows
            // are invisible; only THEN do they fade in at their final y.
            UIView.animate(withDuration: 0.20, delay: 0.25,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                rows.forEach { $0.alpha = 1 }
            } completion: { _ in self.view.isUserInteractionEnabled = true }
        }
    }

    private func transitionContent(forward: Bool, change: () -> Void) {
        view.layoutIfNeeded()
        let old = scroll
        let replacement = BubbleScrollView()
        replacement.alwaysBounceVertical = false
        replacement.isScrollEnabled = false
        replacement.delaysContentTouches = false
        replacement.canCancelContentTouches = true
        replacement.contentInsetAdjustmentBehavior = .never
        let newStack = UIStackView()
        newStack.axis = .vertical
        newStack.spacing = 10
        replacement.addSubview(newStack)
        pageWindow.addSubview(replacement)
        scroll = replacement
        stack = newStack
        change()
        rebuild()
        view.layoutIfNeeded()
        let distance = pageWindow.bounds.width
        replacement.transform = CGAffineTransform(translationX: forward ? distance : -distance, y: 0)
        view.isUserInteractionEnabled = false
        // Both pages remain real UIKit views while sliding. A snapshot would
        // rasterize Futura labels and make them visibly pixelated in motion.
        UIView.animate(withDuration: 0.34, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState]) {
            old.transform = CGAffineTransform(translationX: forward ? -distance : distance, y: 0)
            replacement.transform = .identity
        } completion: { _ in
            old.removeFromSuperview()
            self.view.isUserInteractionEnabled = true
        }
    }
    private func transitionPage(to next: Bool) {
        guard details != next else { return }
        transitionContent(forward: next) { details = next }
    }
    @objc private func showDetails() {
        onInteraction?(optionsButton, optionsButton.wasPressedByPencil)
        transitionPage(to: true)
    }
    @objc private func backPage() {
        onInteraction?(back, back.wasPressedByPencil)
        transitionPage(to: false)
    }
}

private final class PenWavePreview: UIView {
    var family: PenFamily = .main { didSet { setNeedsDisplay() } }
    var kind = "ballpoint" { didSet { setNeedsDisplay() } }
    var color: UIColor = .black { didSet { setNeedsDisplay() } }
    var widthMM: Double = 0.9 { didSet { setNeedsDisplay() } }
    var pressure = 2 { didSet { setNeedsDisplay() } }
    var sharpness = 50 { didSet { setNeedsDisplay() } }
    var rounding = 0 { didSet { setNeedsDisplay() } }
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 25 else { return }
        let y = bounds.midY
        let width = max(2.5, min(22, CGFloat(widthMM) * 4.0))
        let startX: CGFloat = family == .tape ? 109 : family == .marker ? 24 : 12
        let endX = bounds.maxX - (family == .marker ? 24 : 12)
        guard endX > startX else { return }
        let amplitude: CGFloat = family == .marker ? 10 : 16
        let span: CGFloat = endX - startX
        var points: [CGPoint] = []
        points.reserveCapacity(37)
        for i in 0...36 {
            let fraction: CGFloat = CGFloat(i) / 36
            let angle: CGFloat = fraction * 2 * .pi
            let x: CGFloat = startX + span * fraction
            let rounded = family == .marker && kind == "rounded"
            let ease = fraction * fraction * (3 - 2 * fraction)
            let rise: CGFloat = rounded ? 22 * ease : 0
            let wave: CGFloat = rounded ? sin(angle) * amplitude * (1 - fraction) * (1 - fraction) :
                sin(angle) * amplitude
            points.append(CGPoint(x: x, y: y + wave - rise))
        }
        ctx.saveGState()
        if family == .tape {
            ("Hide Content" as NSString).draw(at: CGPoint(x: 20, y: y - 14), withAttributes: [
                .font: UIFont(name: "Noteworthy-Bold", size: 18) ??
                    UIFont.italicSystemFont(ofSize: 18),
                .foregroundColor: UIColor.systemGray])
            let rolls = points.indices.map { CGFloat($0) / 36 * .pi / 2 }
            let shape = TapeNib.sweptPath(points: points, height: max(22, width * 1.5), rolls: rolls)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: max(0.4, 1.5 * max(22, width * 1.5) / 720))
            ctx.addPath(shape)
            ctx.setFillColor(UIColor.gray.withAlphaComponent(0.22).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(shape)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        } else if family == .marker {
            // The marker preview is yellow, not gray. Round shows its broad
            // actual tip; rounded demonstrates a rectangle-like initial nib
            // tapering toward a ninety-degree Pencil Pro roll.
            ctx.setFillColor(UIColor(red: 0.97, green: 0.82, blue: 0.20, alpha: 0.5).cgColor)
            if kind == "rounded" {
                // A vertical nib at the final point makes the visible end
                // horizontal; zero roll made it look ninety degrees wrong.
                let rolls = points.indices.map { i in
                    let t = CGFloat(i) / 36
                    return (t * t * (3 - 2 * t)) * .pi / 2
                }
                let widths = points.indices.map { i in 34 - CGFloat(i) / 36 * 5 }
                ctx.addPath(MarkerNib.sweptPath(points: points, widths: widths, rolls: rolls))
                ctx.fillPath()
            } else {
                ctx.setStrokeColor(UIColor(red: 0.97, green: 0.82, blue: 0.20, alpha: 0.5).cgColor)
                ctx.setLineWidth(32)
                ctx.setLineCap(.round)
                ctx.move(to: points[0])
                for point in points.dropFirst() { ctx.addLine(to: point) }
                ctx.strokePath()
            }
        } else if family == .pencil {
            // V108 (#9): Render preview wave with Apple's native PencilKit Crayon (.crayon)
            // so the Buntstift preview matches the native Wachsmalstift drawn on canvas!
            let resolvedColor = color.resolvedColor(with: traitCollection)
            let sampleCount = 72
            var pkPoints: [PKStrokePoint] = []
            pkPoints.reserveCapacity(sampleCount + 1)
            let basePointSize = max(6.0, min(20.0, width * 2.2))
            for i in 0...sampleCount {
                let t = CGFloat(i) / CGFloat(sampleCount)
                let step = t * 36
                let a = min(35, Int(step))
                let frac = step - CGFloat(a)
                let pt = CGPoint(x: points[a].x + (points[a + 1].x - points[a].x) * frac,
                                 y: points[a].y + (points[a + 1].y - points[a].y) * frac)
                let force: CGFloat = 0.25 + 0.72 * pow(sin(.pi * t), 0.85)
                let altitude: CGFloat = t > 0.60 ? max(0.32, .pi / 2 - (t - 0.60) * 2.3) : (.pi / 2)
                let tiltFactor: CGFloat = 1 + max(0, (.pi / 2 - altitude) / (.pi / 2)) * 0.9
                let diam = basePointSize * (0.85 + 0.28 * sqrt(force)) * tiltFactor
                let az = atan2(points[a + 1].y - points[a].y, points[a + 1].x - points[a].x)
                pkPoints.append(PKStrokePoint(
                    location: pt,
                    timeOffset: Double(i) / 60.0,
                    size: CGSize(width: diam, height: diam),
                    opacity: min(1.0, 0.30 + 0.70 * force),
                    force: force,
                    azimuth: az,
                    altitude: altitude))
            }
            let pkStroke = PKStroke(
                ink: PKInk(.crayon, color: resolvedColor),
                path: PKStrokePath(controlPoints: pkPoints, creationDate: Date()))
            let drawing = PKDrawing(strokes: [pkStroke])
            var crayonImage: UIImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                crayonImage = drawing.image(from: bounds, scale: max(2, traitCollection.displayScale))
            }
            if let cgImg = crayonImage?.cgImage {
                ctx.saveGState()
                ctx.translateBy(x: bounds.minX, y: bounds.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(cgImg, in: CGRect(origin: .zero, size: bounds.size))
                ctx.restoreGState()
            }
        } else if kind == "fountain" && family == .main {
            let forces: [CGFloat] = points.indices.map { i in
                let t = CGFloat(i) / 36
                return 0.18 + 0.70 * pow(max(0, sin(.pi * t)), 1.3)
            }
            ctx.setFillColor(color.resolvedColor(with: traitCollection).cgColor)
            ctx.addPath(FountainNib.sweptPath(points: points, forces: forces,
                rolls: Array(repeating: 0, count: points.count),
                baseWidth: 7, pressure: pressure, rounding: rounding,
                sharpness: sharpness, rotates: false))
            ctx.fillPath()
        } else if kind == "brush" && family == .main {
            let rawWidths: [CGFloat] = points.indices.map { i in
                let t = CGFloat(i) / 36
                let force = 0.04 + 0.64 * pow(max(0, sin(.pi * t)), 1.25)
                return width * BrushNib.widthFactor(pressure: force, sensitivity: pressure, baseWidthRef: width)
            }
            let maxPreviewDiameter = max(24, bounds.height - amplitude * 2 - 12)
            let peak = rawWidths.max() ?? 1
            let scale = peak > maxPreviewDiameter ? (maxPreviewDiameter / peak) : 1
            let widths = rawWidths.map { $0 * scale }
            ctx.setFillColor(color.resolvedColor(with: traitCollection).cgColor)
            ctx.addPath(BrushNib.sweptPath(points: points, widths: widths))
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(color.resolvedColor(with: traitCollection).cgColor)
            ctx.setLineWidth(width)
            ctx.setLineCap(kind == "fountain" ? .butt : .round)
            ctx.move(to: points[0])
            for point in points.dropFirst() { ctx.addLine(to: point) }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

private final class FeedbackSlider: UISlider {
    private(set) var wasPressedByPencil = false
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }
}

// Dedicated thickness control: the track grows physically from left to right
// and the large, accessible handle follows the Pencil without rebuilding UI.
final class PenThicknessSlider: UIControl {
    var minimumValue: Float = 0.1 { didSet { setNeedsDisplay(); layoutThumb() } }
    var maximumValue: Float = 2 { didSet { setNeedsDisplay(); layoutThumb() } }
    var value: Float = 0.9 { didSet { setNeedsDisplay(); layoutThumb() } }
    /// V187 (#20): Fired whenever active drag starts/ends so headers hide `mm` while dragging.
    var onDraggingChanged: ((Bool) -> Void)?
    var isDraggingThumb: Bool { dragging }
    private let thumb = UIView()
    private let caption = UILabel()
    private let inkDot = UIView()
    private(set) var wasPressedByPencil = false
    private var dragging = false {
        didSet {
            caption.isHidden = false
            layoutThumb(animated: true)
            if oldValue != dragging {
                onDraggingChanged?(dragging)
            }
        }
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = [.adjustable]
        backgroundColor = .clear
        thumb.backgroundColor = .white
        thumb.layer.borderWidth = 1
        thumb.layer.borderColor = UIColor.systemGray2.cgColor
        thumb.layer.shadowColor = UIColor.black.cgColor
        thumb.layer.shadowOpacity = 0.26
        thumb.layer.shadowRadius = 4
        thumb.layer.shadowOffset = CGSize(width: 0, height: 2)
        thumb.isUserInteractionEnabled = false
        addSubview(thumb)
        caption.font = AppTheme.futuraDemi(11)
        caption.textColor = .black
        caption.textAlignment = .center
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.7
        caption.alpha = 0
        thumb.addSubview(caption)
        inkDot.backgroundColor = .black
        inkDot.isUserInteractionEnabled = false
        thumb.addSubview(inkDot)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        layoutThumb()
    }
    private func layoutThumb(animated: Bool = false) {
        let fraction = CGFloat((value - minimumValue) / max(0.001, maximumValue - minimumValue))
        let x = 16 + fraction * max(1, bounds.width - 32)
        // The white grip expands upward to a FIXED size during a drag;
        // the ink dot stays in the lower half and the mm value appears above.
        let width: CGFloat = dragging ? 82 : 42
        let height: CGFloat = dragging ? 110 : 42
        let bottom = bounds.midY + (dragging ? 25 : 21)
        let target = CGRect(x: x - width / 2, y: bottom - height, width: width, height: height)
        caption.text = String(format: "%.2f mm", Double(value))
        let changes = {
            self.thumb.frame = target
            self.thumb.layer.cornerRadius = width / 2
            self.caption.frame = CGRect(x: 2, y: self.dragging ? 24 : 8,
                                        width: width - 4, height: 20)
            self.caption.alpha = self.dragging ? 1 : 0
            let dot: CGFloat = max(5, min(22, 5 + CGFloat(self.value - self.minimumValue) /
                CGFloat(max(0.001, self.maximumValue - self.minimumValue)) * 17))
            self.inkDot.frame = CGRect(x: (width - dot) / 2,
                                       y: height * (self.dragging ? 0.73 : 0.5) - dot / 2,
                                       width: dot, height: dot)
            self.inkDot.layer.cornerRadius = dot / 2
        }
        if animated {
            UIView.animate(withDuration: 0.17, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
        } else { changes() }
    }
    private func update(_ touch: UITouch) {
        let fraction = max(0, min(1, (touch.location(in: self).x - 16) / max(1, bounds.width - 32)))
        let next = minimumValue + Float(fraction) * (maximumValue - minimumValue)
        guard abs(next - value) > 0.001 else { return }
        value = next
        sendActions(for: .valueChanged)
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        sendActions(for: .touchDown)
        if let first = touches.first { update(first) }
        dragging = true // Animate up from the thumb's new resting position.
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let first = touches.first { update(first) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let first = touches.first { update(first) }
        dragging = false
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        dragging = false
    }
    override func accessibilityIncrement() {
        value = min(maximumValue, value + 0.05)
        sendActions(for: .valueChanged)
    }
    override func accessibilityDecrement() {
        value = max(minimumValue, value - 0.05)
        sendActions(for: .valueChanged)
    }
    override func draw(_ rect: CGRect) {
        let left: CGFloat = 16, right = bounds.maxX - 16, y = bounds.midY
        let track = UIBezierPath()
        track.move(to: CGPoint(x: left, y: y - 1))
        track.addLine(to: CGPoint(x: right, y: y - 22))
        track.addLine(to: CGPoint(x: right, y: y + 22))
        track.addLine(to: CGPoint(x: left, y: y + 1))
        track.close()
        UIColor.systemGray3.setFill()
        track.fill()
    }
}

/// V187 (#18): Custom Corner Rounding ("Abrundung") slider matching `PenThicknessSlider`,
/// featuring a uniform-height grey bar background, strict 10% elastic step snapping (0%–100%,
/// no values in between), and a constant-size inner square whose corner radius tracks the
/// selected rounding (far left = sharp square, far right = full rounding / circle).
final class CornerRoundingSlider: UIControl {
    /// Strict integer step in `0...10` representing `0%, 10%, ..., 100%`.
    var step: Int = 0 {
        didSet {
            let clamped = max(0, min(10, step))
            if clamped != step { step = clamped; return }
            if oldValue != clamped {
                layoutThumb(animated: !isDraggingThumb ? false : true, springSnap: isDraggingThumb)
            } else {
                layoutThumb(animated: false)
            }
        }
    }
    var percent: Int {
        get { step * 10 }
        set { step = max(0, min(10, (newValue + 5) / 10)) }
    }
    var onDraggingChanged: ((Bool) -> Void)?
    private(set) var wasPressedByPencil = false
    var isDraggingThumb: Bool { dragging }

    private let thumb = UIView()
    private let caption = UILabel()
    private let shapeGlyph = UIView()
    private var elasticOffsetX: CGFloat = 0
    private var dragging = false {
        didSet {
            caption.isHidden = false
            layoutThumb(animated: true, springSnap: true)
            if oldValue != dragging {
                onDraggingChanged?(dragging)
            }
        }
    }
    private var canvasFeedbackStorage: UIFeedbackGenerator?
    @available(iOS 17.5, *)
    private var canvasFeedback: UICanvasFeedbackGenerator {
        if let cached = canvasFeedbackStorage as? UICanvasFeedbackGenerator { return cached }
        let gen = UICanvasFeedbackGenerator(view: self)
        canvasFeedbackStorage = gen
        return gen
    }
    private lazy var selectionFeedback: UISelectionFeedbackGenerator = {
        if #available(iOS 17.5, *) { return UISelectionFeedbackGenerator(view: self) }
        return UISelectionFeedbackGenerator()
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = [.adjustable]
        backgroundColor = .clear
        clipsToBounds = false

        thumb.backgroundColor = .white
        thumb.layer.borderWidth = 1
        thumb.layer.borderColor = UIColor.systemGray2.cgColor
        thumb.layer.shadowColor = UIColor.black.cgColor
        thumb.layer.shadowOpacity = 0.26
        thumb.layer.shadowRadius = 4
        thumb.layer.shadowOffset = CGSize(width: 0, height: 2)
        thumb.isUserInteractionEnabled = false
        addSubview(thumb)

        caption.font = AppTheme.futuraDemi(11)
        caption.textColor = .black
        caption.textAlignment = .center
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.7
        caption.alpha = 0
        thumb.addSubview(caption)

        shapeGlyph.backgroundColor = .black
        shapeGlyph.layer.cornerCurve = .continuous
        shapeGlyph.isUserInteractionEnabled = false
        thumb.addSubview(shapeGlyph)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func setStep(_ newStep: Int, animated: Bool) {
        let clamped = max(0, min(10, newStep))
        step = clamped
        elasticOffsetX = 0
        layoutThumb(animated: animated, springSnap: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutThumb(animated: false)
    }

    private func layoutThumb(animated: Bool = false, springSnap: Bool = false) {
        let inset: CGFloat = 21
        let span = max(1, bounds.width - inset * 2)
        let frac = CGFloat(step) / 10.0
        let x = inset + frac * span + (dragging ? elasticOffsetX : 0)

        let width: CGFloat = dragging ? 82 : 42
        let height: CGFloat = dragging ? 110 : 42
        let bottom = bounds.midY + (dragging ? 25 : 21)
        let target = CGRect(x: x - width / 2, y: bottom - height, width: width, height: height)
        caption.text = "\(step * 10)%"
        accessibilityValue = "\(step * 10)%"

        // Constant-size square whose corner radius adapts from 0 (sharp square) to side/2 (round).
        let side: CGFloat = 17
        let cornerRadius = frac * (side * 0.5)
        let changes = {
            self.thumb.frame = target
            self.thumb.layer.cornerRadius = width / 2
            self.caption.frame = CGRect(x: 2, y: self.dragging ? 24 : 8,
                                        width: width - 4, height: 20)
            self.caption.alpha = self.dragging ? 1 : 0
            self.shapeGlyph.frame = CGRect(
                x: (width - side) / 2,
                y: height * (self.dragging ? 0.73 : 0.5) - side / 2,
                width: side,
                height: side
            )
            self.shapeGlyph.layer.cornerRadius = cornerRadius
        }
        if animated {
            if springSnap {
                UIView.animate(withDuration: 0.24, delay: 0,
                               usingSpringWithDamping: 0.64, initialSpringVelocity: 0.35,
                               options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: changes)
            } else {
                UIView.animate(withDuration: 0.16, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: changes)
            }
        } else {
            changes()
        }
    }

    private func update(from touch: UITouch, isInitial: Bool = false) {
        let inset: CGFloat = 21
        let span = max(1, bounds.width - inset * 2)
        let rawLoc = touch.location(in: self).x
        let rawFrac = max(0, min(1, (rawLoc - inset) / span))
        let scaled = rawFrac * 10.0
        let nearest = max(0, min(10, Int(scaled.rounded())))
        let stepWidth = span / 10.0
        // Subtle elastic tug (±22% of a step) inside the current detent before snapping cleanly.
        let deltaSteps = scaled - CGFloat(nearest)
        elasticOffsetX = deltaSteps * stepWidth * 0.22

        if nearest != step {
            step = nearest
            if wasPressedByPencil, #available(iOS 17.5, *) {
                canvasFeedback.alignmentOccurred(at: touch.location(in: self))
                canvasFeedback.prepare()
            } else {
                selectionFeedback.selectionChanged()
                selectionFeedback.prepare()
            }
            sendActions(for: .valueChanged)
        } else if !isInitial {
            layoutThumb(animated: false)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, let first = touches.first else { return }
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        if wasPressedByPencil, #available(iOS 17.5, *) {
            canvasFeedback.prepare()
        } else {
            selectionFeedback.prepare()
        }
        sendActions(for: .touchDown)
        update(from: first, isInitial: true)
        dragging = true
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, dragging, let first = touches.first else { return }
        update(from: first)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard dragging else { return }
        if let first = touches.first { update(from: first) }
        elasticOffsetX = 0
        dragging = false
        sendActions(for: .touchUpInside)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard dragging else { return }
        elasticOffsetX = 0
        dragging = false
        sendActions(for: .touchCancel)
    }

    override func accessibilityIncrement() {
        guard step < 10 else { return }
        step += 1
        sendActions(for: .valueChanged)
    }

    override func accessibilityDecrement() {
        guard step > 0 else { return }
        step -= 1
        sendActions(for: .valueChanged)
    }

    override func draw(_ rect: CGRect) {
        let inset: CGFloat = 16
        let barH: CGFloat = 24
        let barRect = CGRect(x: inset, y: bounds.midY - barH * 0.5,
                             width: max(4, bounds.width - inset * 2), height: barH)
        // Uniform-height grey rounded bar (not tapered).
        let track = UIBezierPath(roundedRect: barRect, cornerRadius: barH * 0.5)
        UIColor.systemGray3.setFill()
        track.fill()

        // Subtle detent dots at each exact 10% step (10%–90%).
        let thumbInset: CGFloat = 21
        let span = max(1, bounds.width - thumbInset * 2)
        UIColor.systemGray2.withAlphaComponent(0.75).setFill()
        for i in 1...9 {
            let dotX = thumbInset + (CGFloat(i) / 10.0) * span
            let dotR: CGFloat = 1.6
            UIBezierPath(ovalIn: CGRect(x: dotX - dotR, y: bounds.midY - dotR,
                                        width: dotR * 2, height: dotR * 2)).fill()
        }
    }
}

/// V202 (#34): discrete percentage slider in the app's typical slider style —
/// the same uniform grey bar, white grip with caption-above-while-dragging,
/// per-step haptic feedback and elastic snap as `CornerRoundingSlider`, but on
/// an arbitrary set of stops (Strichvorschau deckkraft: 25 / 50 / 75 / 100 %).
/// A plain `UISlider` looked foreign in the settings card.
final class StepPercentSlider: UIControl {
    /// Ascending discrete stop values in percent (default `25, 50, 75, 100`).
    var steps: [Int] = [25, 50, 75, 100] {
        didSet {
            if steps.isEmpty { steps = [100]; return }
            stepIndex = min(stepIndex, steps.count - 1)
        }
    }
    /// Index into `steps`; clamped automatically.
    var stepIndex: Int = 2 {
        didSet {
            let clamped = max(0, min(steps.count - 1, stepIndex))
            if clamped != stepIndex { stepIndex = clamped; return }
            layoutThumb(animated: !isDraggingThumb ? false : true, springSnap: isDraggingThumb)
        }
    }
    /// Current stop value in percent (e. `75`).
    var percent: Int { steps[max(0, min(steps.count - 1, stepIndex))] }
    var onDraggingChanged: ((Bool) -> Void)?
    private(set) var wasPressedByPencil = false
    var isDraggingThumb: Bool { dragging }

    private let thumb = UIView()
    private let caption = UILabel()
    private let inkDot = UIView()
    private var elasticOffsetX: CGFloat = 0
    private var dragging = false {
        didSet {
            caption.isHidden = false
            layoutThumb(animated: true, springSnap: true)
            if oldValue != dragging { onDraggingChanged?(dragging) }
        }
    }
    private var canvasFeedbackStorage: UIFeedbackGenerator?
    @available(iOS 17.5, *)
    private var canvasFeedback: UICanvasFeedbackGenerator {
        if let cached = canvasFeedbackStorage as? UICanvasFeedbackGenerator { return cached }
        let gen = UICanvasFeedbackGenerator(view: self)
        canvasFeedbackStorage = gen
        return gen
    }
    private lazy var selectionFeedback: UISelectionFeedbackGenerator = {
        if #available(iOS 17.5, *) { return UISelectionFeedbackGenerator(view: self) }
        return UISelectionFeedbackGenerator()
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = [.adjustable]
        backgroundColor = .clear
        clipsToBounds = false

        thumb.backgroundColor = .white
        thumb.layer.borderWidth = 1
        thumb.layer.borderColor = UIColor.systemGray2.cgColor
        thumb.layer.shadowColor = UIColor.black.cgColor
        thumb.layer.shadowOpacity = 0.26
        thumb.layer.shadowRadius = 4
        thumb.layer.shadowOffset = CGSize(width: 0, height: 2)
        thumb.isUserInteractionEnabled = false
        addSubview(thumb)

        caption.font = AppTheme.futuraDemi(11)
        caption.textColor = .black
        caption.textAlignment = .center
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.7
        caption.alpha = 0
        thumb.addSubview(caption)

        inkDot.backgroundColor = .black
        inkDot.isUserInteractionEnabled = false
        thumb.addSubview(inkDot)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func setStepIndex(_ index: Int, animated: Bool) {
        stepIndex = index
        elasticOffsetX = 0
        layoutThumb(animated: animated, springSnap: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutThumb(animated: false)
    }

    private var thumbInset: CGFloat { 21 }

    private func layoutThumb(animated: Bool = false, springSnap: Bool = false) {
        let inset = thumbInset
        let span = max(1, bounds.width - inset * 2)
        let frac = steps.count > 1 ? CGFloat(stepIndex) / CGFloat(steps.count - 1) : 0
        let x = inset + frac * span + (dragging ? elasticOffsetX : 0)

        let width: CGFloat = dragging ? 82 : 42
        let height: CGFloat = dragging ? 110 : 42
        let bottom = bounds.midY + (dragging ? 25 : 21)
        let target = CGRect(x: x - width / 2, y: bottom - height, width: width, height: height)
        caption.text = "\(percent)%"
        accessibilityValue = "\(percent)%"
        accessibilityHint = nil

        let changes = {
            self.thumb.frame = target
            self.thumb.layer.cornerRadius = width / 2
            self.caption.frame = CGRect(x: 2, y: self.dragging ? 24 : 8,
                                        width: width - 4, height: 20)
            self.caption.alpha = self.dragging ? 1 : 0
            // Ink dot grows with the selected stop, like `PenThicknessSlider`.
            let dot: CGFloat = max(5, min(22, 5 + frac * 17))
            self.inkDot.frame = CGRect(x: (width - dot) / 2,
                                       y: height * (self.dragging ? 0.73 : 0.5) - dot / 2,
                                       width: dot, height: dot)
            self.inkDot.layer.cornerRadius = dot / 2
        }
        if animated {
            if springSnap {
                UIView.animate(withDuration: 0.24, delay: 0,
                               usingSpringWithDamping: 0.64, initialSpringVelocity: 0.35,
                               options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: changes)
            } else {
                UIView.animate(withDuration: 0.16, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: changes)
            }
        } else {
            changes()
        }
    }

    private func update(from touch: UITouch, isInitial: Bool = false) {
        guard steps.count > 1 else { return }
        let inset = thumbInset
        let span = max(1, bounds.width - inset * 2)
        let rawLoc = touch.location(in: self).x
        let rawFrac = max(0, min(1, (rawLoc - inset) / span))
        // Nearest stop on an evenly spaced grid of the configured values.
        let scaled = rawFrac * CGFloat(steps.count - 1)
        let nearest = max(0, min(steps.count - 1, Int(scaled.rounded())))
        let stepWidth = span / CGFloat(steps.count - 1)
        let deltaSteps = scaled - CGFloat(nearest)
        elasticOffsetX = deltaSteps * stepWidth * 0.22

        if nearest != stepIndex {
            stepIndex = nearest
            if wasPressedByPencil, #available(iOS 17.5, *) {
                canvasFeedback.alignmentOccurred(at: touch.location(in: self))
                canvasFeedback.prepare()
            } else {
                selectionFeedback.selectionChanged()
                selectionFeedback.prepare()
            }
            sendActions(for: .valueChanged)
        } else if !isInitial {
            layoutThumb(animated: false)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, let first = touches.first else { return }
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        if wasPressedByPencil, #available(iOS 17.5, *) {
            canvasFeedback.prepare()
        } else {
            selectionFeedback.prepare()
        }
        sendActions(for: .touchDown)
        update(from: first, isInitial: true)
        dragging = true
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, dragging, let first = touches.first else { return }
        update(from: first)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard dragging else { return }
        if let first = touches.first { update(from: first) }
        elasticOffsetX = 0
        dragging = false
        sendActions(for: .touchUpInside)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard dragging else { return }
        elasticOffsetX = 0
        dragging = false
        sendActions(for: .touchCancel)
    }

    override func accessibilityIncrement() {
        guard stepIndex < steps.count - 1 else { return }
        stepIndex += 1
        sendActions(for: .valueChanged)
    }

    override func accessibilityDecrement() {
        guard stepIndex > 0 else { return }
        stepIndex -= 1
        sendActions(for: .valueChanged)
    }

    override func draw(_ rect: CGRect) {
        let inset: CGFloat = 16
        let barH: CGFloat = 24
        let barRect = CGRect(x: inset, y: bounds.midY - barH * 0.5,
                             width: max(4, bounds.width - inset * 2), height: barH)
        // Uniform-height grey rounded bar — the app's standard slider track.
        let track = UIBezierPath(roundedRect: barRect, cornerRadius: barH * 0.5)
        UIColor.systemGray3.setFill()
        track.fill()

        // Detent dot at every configured stop.
        let thumbInset = self.thumbInset
        let span = max(1, bounds.width - thumbInset * 2)
        UIColor.systemGray2.withAlphaComponent(0.75).setFill()
        for i in 0..<steps.count {
            let frac = steps.count > 1 ? CGFloat(i) / CGFloat(steps.count - 1) : 0
            let dotX = thumbInset + frac * span
            let dotR: CGFloat = 1.6
            UIBezierPath(ovalIn: CGRect(x: dotX - dotR, y: bounds.midY - dotR,
                                        width: dotR * 2, height: dotR * 2)).fill()
        }
    }
}
