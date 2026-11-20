import UIKit

// Adaptive native popover anchored to the control in Bar 3. Every option is
// backed by PenSettingsStore; rebuilding changes the popover height by subtype.
final class PenSettingsViewController: UIViewController {
    enum Section { case tool, size(Int) }
    private let family: PenFamily
    private let section: Section
    private let store: PenSettingsStore
    var onChange: (() -> Void)?
    var onRemoveTapes: (() -> Void)?
    var hasTapes = false
    private var details = false
    private let header = UIView()
    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let back = GlassBackButton(frame: .zero)
    private let optionsButton = GlassBackButton(frame: .zero)
    private let pageWindow = UIView()
    private var scroll = UIScrollView()
    private var stack = UIStackView()
    private var contentHeight: CGFloat = 0
    private weak var previewView: PenWavePreview?
    private var adjustingSlider = false
    private var sliderRefreshTask: DispatchWorkItem?

    init(family: PenFamily, section: Section, store: PenSettingsStore) {
        self.family = family
        self.section = section
        self.store = store
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .popover
        preferredContentSize = CGSize(width: 380, height: 290)
    }
    required init?(coder: NSCoder) { fatalError("Use init(family:section:store:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface
        view.layer.cornerRadius = 20
        view.clipsToBounds = true
        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        header.backgroundColor = AppTheme.surface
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
        scroll.alwaysBounceVertical = true
        pageWindow.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 10
        scroll.addSubview(stack)
        rebuild()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        header.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 62)
        heading.frame = CGRect(x: 66, y: 12, width: view.bounds.width - 132, height: 38)
        back.frame = CGRect(x: 8, y: 5, width: 50, height: 50)
        optionsButton.frame = back.frame
        close.frame = CGRect(x: view.bounds.width - 58, y: 5, width: 50, height: 50)
        pageWindow.frame = CGRect(x: 14, y: 64, width: view.bounds.width - 28,
                                  height: view.bounds.height - 72)
        scroll.frame = pageWindow.bounds
        stack.frame = CGRect(x: 0, y: 0, width: scroll.bounds.width,
                             height: contentHeight + CGFloat(max(0, stack.arrangedSubviews.count - 1)) * stack.spacing)
        scroll.contentSize = stack.bounds.size
    }

    private func append(_ view: UIView, height: CGFloat) {
        view.frame = CGRect(x: 0, y: 0, width: 350, height: height)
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
    private func preview(_ options: PenFamilyOptions) {
        let preview = PenWavePreview()
        preview.family = family
        preview.kind = options.activeKind
        preview.color = PenPalette.color(options.colors[options.activeColor])
        preview.backgroundColor = .clear
        preview.widthMM = options.sizes[options.activeSize]
        previewView = preview
        append(preview, height: family == .tape ? 46 : 34)
    }
    private func types(_ options: PenFamilyOptions) {
        let kinds: [(String, String, String)] = family == .main ? [
            ("fountain", "Füller", "Fountain"),
            ("ballpoint", "Kugelschreiber", "Ballpoint"),
            ("brush", "Pinsel", "Brush")] : [
            ("round", "Rund", "MarkerRound"),
            ("rounded", "Abgerundet", "MarkerRounded")]
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        for (kind, caption, image) in kinds {
            let button = AccessoryButton(frame: .zero)
            button.restingColor = AppTheme.modeRest
            button.isSelectedMode = options.activeKind == kind
            button.accessibilityLabel = caption
            let glyph = UIImageView(image: UIImage(named: image, in: .module, compatibleWith: nil))
            glyph.contentMode = .scaleAspectFit
            glyph.isUserInteractionEnabled = false
            glyph.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(glyph)
            let label = UILabel()
            label.text = caption
            label.font = AppTheme.futuraDemi(12)
            label.textAlignment = .center
            label.textColor = options.activeKind == kind ? .white : AppTheme.ink
            label.adjustsFontSizeToFitWidth = true
            label.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(label)
            NSLayoutConstraint.activate([
                glyph.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                glyph.topAnchor.constraint(equalTo: button.topAnchor, constant: 4),
                glyph.widthAnchor.constraint(equalToConstant: 53),
                glyph.heightAnchor.constraint(equalToConstant: 45),
                label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
                label.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -7)
            ])
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.transitionContent(forward: true) {
                    self.store.edit(self.family) { $0.activeKind = kind }
                    self.onChange?()
                }
            }, for: .touchUpInside)
            row.addArrangedSubview(button)
        }
        append(row, height: 89)
    }
    private func slider(_ label: String, value: Double, range: ClosedRange<Double>,
                        steps: Int = 0, enabled: Bool = true,
                        action: @escaping (Double) -> Void) {
        let row = UIView()
        row.alpha = enabled ? 1 : 0.42
        let caption = UILabel(frame: CGRect(x: 8, y: 0, width: 326, height: 25))
        func updateCaption(_ value: Double) {
            let measurement: String
            if label == "Druckempfindlichkeit" { measurement = "Stufe \(Int(value) + 1) von 5" }
            else if label == "Rundung der Spitze" { measurement = "Stufe \(Int(value) + 1) von 4" }
            else if range.upperBound == 100 { measurement = "\(Int(value))%" }
            else { measurement = String(format: "%.2f mm", value) }
            caption.text = label + "  " + measurement
        }
        updateCaption(value)
        caption.font = AppTheme.futuraDemi(14)
        caption.textColor = AppTheme.ink
        row.addSubview(caption)
        let control = UISlider(frame: CGRect(x: 8, y: 28, width: 326, height: 29))
        control.minimumValue = Float(range.lowerBound)
        control.maximumValue = Float(range.upperBound)
        control.value = Float(value)
        control.isEnabled = enabled
        control.accessibilityLabel = label
        control.addAction(UIAction { [weak self] _ in
            let raw = Double(control.value)
            let result = steps > 0 ? (raw * Double(steps) / range.upperBound).rounded() *
                range.upperBound / Double(steps) : raw
            self?.adjustingSlider = true
            action(result)
            updateCaption(result)
            // No rebuild while dragging: replacing the slider under the
            // Pencil caused flicker and lost tracking on every value change.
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
        append(row, height: 62)
    }
    private func toggle(_ label: String, enabled: Bool = true, value: Bool,
                        action: @escaping (Bool) -> Void) {
        let row = UIView()
        row.backgroundColor = AppTheme.hover.withAlphaComponent(0.22)
        row.layer.cornerRadius = 10
        row.alpha = enabled ? 1 : 0.45
        let caption = UILabel(frame: CGRect(x: 11, y: 5, width: 260, height: 32))
        caption.font = AppTheme.futuraDemi(14)
        caption.text = label
        caption.textColor = AppTheme.ink
        caption.adjustsFontSizeToFitWidth = true
        row.addSubview(caption)
        let control = UISwitch(frame: CGRect(x: 283, y: 5, width: 51, height: 31))
        control.isOn = value
        control.isEnabled = enabled
        control.accessibilityLabel = label
        control.addAction(UIAction { _ in action(control.isOn) }, for: .valueChanged)
        row.addSubview(control)
        append(row, height: 42)
    }
    private func actionRow(_ title: String, chevron: Bool = false, enabled: Bool = true,
                           destructive: Bool = false, action: @escaping () -> Void) {
        let button = AccessoryButton(frame: .zero)
        button.restingColor = AppTheme.hover.withAlphaComponent(0.22)
        button.isEnabled = enabled
        button.alpha = enabled ? 1 : 0.42
        let caption = UILabel()
        caption.text = title + (chevron ? "  ›" : "")
        caption.textColor = destructive ? .systemRed : AppTheme.ink
        caption.font = AppTheme.futuraDemi(14)
        caption.isUserInteractionEnabled = false
        caption.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(caption)
        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 12),
            caption.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12),
            caption.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        button.accessibilityLabel = caption.text
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        append(button, height: 39)
    }
    private func edit(_ change: (inout PenFamilyOptions) -> Void) {
        store.edit(family, change)
        if adjustingSlider {
            let options = store.options(family)
            previewView?.widthMM = options.sizes[options.activeSize]
        } else {
            onChange?()
            rebuild()
        }
    }
    private func confirm(_ title: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: "Das kann nicht rückgängig gemacht werden!",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { _ in action() })
        present(alert, animated: true)
    }
    private func rebuild() {
        guard isViewLoaded else { return }
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        contentHeight = 0
        let options = store.options(family)
        let sizing: Int?
        if case .size(let index) = section { sizing = index } else { sizing = nil }
        heading.text = sizing == nil ? (details ? "Einstellungen" : family.title) :
            (details ? "Einstellungen" : "Stricheinstellungen")
        back.isHidden = !details
        optionsButton.isHidden = details || sizing == nil
        if let index = sizing {
            preview(options)
            if details {
                actionRow("Strich zurücksetzen", destructive: true) { [weak self] in
                    guard let self else { return }
                    self.confirm("Strich zurücksetzen") {
                        self.edit { o in
                            o.sizes[index] = self.family.initialSizes[index]
                            o.patterns[index] = .solid
                        }
                    }
                }
            } else {
                if family == .main || family == .shape {
                    let segment = UISegmentedControl(items: PenLinePattern.allCases.map(\.title))
                    segment.selectedSegmentIndex = PenLinePattern.allCases.firstIndex(of: options.patterns[index]) ?? 0
                    segment.addAction(UIAction { [weak self] _ in
                        self?.edit { $0.patterns[index] = PenLinePattern.allCases[segment.selectedSegmentIndex] }
                    }, for: .valueChanged)
                    append(segment, height: 38)
                }
                slider("Stärke des Stiftes", value: options.sizes[index], range: family.sizeRange) { [weak self] mm in
                    self?.edit { $0.sizes[index] = (mm * 20).rounded() / 20 }
                }
            }
        } else if details {
            if family == .main {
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
            let settings = options.subtype
            if family == .main && options.activeKind == "fountain" {
                slider("Schärfe der Spitze", value: Double(settings.sharpness), range: 0...100,
                       steps: 4) { [weak self] v in self?.edit { $0.updateSubtype { $0.sharpness = Int(v) } } }
                slider("Druckempfindlichkeit", value: Double(settings.pressure), range: 0...4,
                       steps: 4) { [weak self] v in self?.edit { $0.updateSubtype { $0.pressure = Int(v) } } }
                slider("Rundung der Spitze", value: Double(settings.rounding), range: 0...3,
                       steps: 3) { [weak self] v in self?.edit { $0.updateSubtype { $0.rounding = Int(v) } } }
            } else if (family == .main && options.activeKind == "brush") {
                slider("Druckempfindlichkeit", value: Double(settings.pressure), range: 0...4,
                       steps: 4) { [weak self] v in self?.edit { $0.updateSubtype { $0.pressure = Int(v) } } }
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
        // Popover height changes as the nib mode changes; long pages scroll.
        let total = contentHeight + CGFloat(max(0, stack.arrangedSubviews.count - 1)) * stack.spacing
        preferredContentSize = CGSize(width: 380, height: min(620, total + 78))
        view.setNeedsLayout()
    }
    private func detailOptions(_ options: PenFamilyOptions) {
        if family == .marker {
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
            fillControls(options)
            resetRow()
        } else if family == .pencil {
            toggle("Zeichnen und Halten", value: options.drawAndHold) { [weak self] on in
                self?.edit { $0.setHold(on) }
            }
            toggle("An anderen Formen ausrichten", enabled: options.drawAndHold,
                   value: options.alignShapes) { [weak self] on in self?.edit { $0.alignShapes = on } }
            fillControls(options)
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
    @objc private func closePanel() { dismiss(animated: true) }
    private func transitionContent(forward: Bool, change: () -> Void) {
        view.layoutIfNeeded()
        let old = scroll
        let replacement = UIScrollView()
        replacement.alwaysBounceVertical = true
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
    @objc private func showDetails() { transitionPage(to: true) }
    @objc private func backPage() { transitionPage(to: false) }
}

private final class PenWavePreview: UIView {
    var family: PenFamily = .main { didSet { setNeedsDisplay() } }
    var kind = "ballpoint" { didSet { setNeedsDisplay() } }
    var color: UIColor = .black { didSet { setNeedsDisplay() } }
    var widthMM: Double = 0.9 { didSet { setNeedsDisplay() } }
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 25 else { return }
        let y = bounds.midY
        let width = max(2.5, min(17, CGFloat(widthMM) * 4.0))
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        if family == .tape {
            ("Hide Content" as NSString).draw(at: CGPoint(x: 12, y: y - 11), withAttributes: [
                .font: AppTheme.futuraDemi(14), .foregroundColor: AppTheme.ink])
            ctx.setAlpha(0.68)
            ctx.setLineWidth(max(12, width))
            ctx.setLineCap(.butt)
        } else if family == .marker {
            ctx.setAlpha(0.52)
            ctx.setLineWidth(kind == "rounded" ? max(8, width) : max(6, width * 0.72))
            ctx.setLineCap(kind == "rounded" ? .butt : .round)
        } else {
            ctx.setLineWidth(family == .pencil ? max(2, width * 0.6) : width)
            ctx.setLineCap(kind == "fountain" ? .butt : .round)
        }
        // A continuous stroke, never a sequence of tilted short dashes.
        ctx.move(to: CGPoint(x: family == .tape ? 128 : 8, y: y))
        ctx.addLine(to: CGPoint(x: bounds.maxX - 8, y: y))
        ctx.strokePath()
        ctx.restoreGState()
    }
}
