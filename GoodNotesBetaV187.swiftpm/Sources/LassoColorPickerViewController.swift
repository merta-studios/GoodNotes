import UIKit

// Self-contained color picker: three HSV gradient controls and a live preview.
// Unlike UIColorPickerViewController this UI belongs
// to the app and preserves the exact selected RGB color via the caller.
final class LassoColorPickerViewController: UIViewController {
    var onChange: ((UIColor) -> Void)?
    var onClearColor: (() -> Void)?
    var allowsClearColor = false { didSet { clearButton.isHidden = !allowsClearColor } }
    var showsDoneButton = true { didSet { doneButton.isHidden = !showsDoneButton } }
    var heading = "Lasso-Farbe" { didSet { titleLabel.text = heading } }
    private var hue: CGFloat = 0
    private var saturation: CGFloat = 1
    private var brightness: CGFloat = 1
    /// V187 (#24): Prevents synchronous RGB round-trip callbacks (`setColor`) from
    /// collapsing `hue`/`saturation` when `brightness == 0` or wrapping `hue == 1.0` back to `0.0`.
    private var isUpdatingFromSlider = false
    private let preview = UIView()
    private let hueSlider = UISlider()
    private let saturationSlider = UISlider()
    private let brightnessSlider = UISlider()
    private let titleLabel = UILabel()
    private let clearButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let gradients = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]

    init(color: UIColor) {
        super.init(nibName: nil, bundle: nil)
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        modalPresentationStyle = .formSheet
        preferredContentSize = CGSize(width: 370, height: 360)
    }
    required init?(coder: NSCoder) { fatalError("Use init(color:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface
        view.layer.cornerRadius = 20
        titleLabel.text = heading
        titleLabel.textColor = AppTheme.ink
        titleLabel.font = AppTheme.futuraDemi(21)
        view.addSubview(titleLabel)
        preview.layer.cornerRadius = 15
        preview.layer.borderWidth = 2
        preview.layer.borderColor = UIColor.white.cgColor
        preview.accessibilityLabel = "Vorschau der \(heading)"
        view.addSubview(preview)
        let controls: [(UISlider, String, Float)] = [
            (hueSlider, "Farbton", Float(hue)),
            (saturationSlider, "Sättigung", Float(saturation)),
            (brightnessSlider, "Helligkeit", Float(brightness))
        ]
        for (index, gradient) in gradients.enumerated() {
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
            gradient.cornerRadius = 4
            gradient.borderWidth = 0.5
            gradient.borderColor = AppTheme.border.cgColor
            view.layer.insertSublayer(gradient, at: UInt32(index))
        }
        for (slider, caption, value) in controls {
            let label = UILabel()
            label.text = caption
            label.font = AppTheme.futuraDemi(15)
            label.textColor = AppTheme.ink
            label.accessibilityLabel = caption
            label.tag = slider === hueSlider ? 1 : slider === saturationSlider ? 2 : 3
            view.addSubview(label)
            slider.value = value
            slider.minimumTrackTintColor = .clear
            slider.maximumTrackTintColor = .clear
            slider.minimumValue = 0
            slider.maximumValue = 1
            slider.accessibilityLabel = caption
            slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
            view.addSubview(slider)
        }
        clearButton.setTitle("Keine Farbe", for: .normal)
        clearButton.titleLabel?.font = AppTheme.futuraDemi(16)
        clearButton.setTitleColor(.systemRed, for: .normal)
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)
        view.addSubview(clearButton)
        clearButton.isHidden = !allowsClearColor
        doneButton.setTitle("Fertig", for: .normal)
        doneButton.titleLabel?.font = AppTheme.futuraDemi(17)
        doneButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(doneButton)
        doneButton.isHidden = !showsDoneButton
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 24, y: 20, width: w - 90, height: 32)
        preview.frame = CGRect(x: w - 65, y: 18, width: 40, height: 40)
        for (index, slider) in [hueSlider, saturationSlider, brightnessSlider].enumerated() {
            let y = CGFloat(index) * 81 + 72
            if let label = view.subviews.first(where: { $0 is UILabel && $0.tag == index + 1 }) {
                label.frame = CGRect(x: 25, y: y, width: w - 50, height: 24)
            }
            slider.frame = CGRect(x: 25, y: y + 29, width: w - 50, height: 34)
            gradients[index].frame = CGRect(x: 37, y: y + 42, width: w - 74, height: 8)
        }
        clearButton.frame = CGRect(x: 22, y: 314, width: 120, height: 38)
        doneButton.frame = CGRect(x: w - 110, y: 314, width: 85, height: 38)
    }

    @objc private func clearTapped() {
        onClearColor?()
        dismiss(animated: true)
    }

    @objc private func sliderChanged() {
        hue = max(0, min(1, CGFloat(hueSlider.value)))
        saturation = max(0, min(1, CGFloat(saturationSlider.value)))
        brightness = max(0, min(1, CGFloat(brightnessSlider.value)))
        refresh()
        isUpdatingFromSlider = true
        defer { isUpdatingFromSlider = false }
        // Clamp emitted hue just shy of 1.0 when at the right edge? No: UIColor(hue: 1) == red (hue 0)
        // which is visually identical to the right edge of the rainbow bar; keeping `isUpdatingFromSlider`
        // + wrap protection in `setColor` ensures dragging to/past the right limit never wraps the thumb back!
        onChange?(UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1))
    }

    func setColor(_ color: UIColor) {
        guard !isUpdatingFromSlider else { return }
        var newH: CGFloat = 0
        var newS: CGFloat = 0
        var newB: CGFloat = 0
        if color.getHue(&newH, saturation: &newS, brightness: &newB, alpha: nil) {
            // Preserve user's hue/saturation when RGB collapses to black (brightness == 0)
            // or achromatic gray/white (saturation == 0), and avoid 1.0 <-> 0.0 red wrap jump.
            let wasAtRightRed = hue >= 0.985 && newH <= 0.015
            if newB <= 0.002 {
                brightness = 0
            } else if newS <= 0.002 {
                saturation = 0
                brightness = newB
            } else {
                hue = wasAtRightRed ? 1.0 : newH
                saturation = newS
                brightness = newB
            }
        }
        guard isViewLoaded else { return }
        if !hueSlider.isTracking { hueSlider.value = Float(hue) }
        if !saturationSlider.isTracking { saturationSlider.value = Float(saturation) }
        if !brightnessSlider.isTracking { brightnessSlider.value = Float(brightness) }
        refresh()
    }

    private func refresh() {
        preview.backgroundColor = UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
        gradients[0].colors = (0...12).map { UIColor(hue: CGFloat($0) / 12,
            saturation: 1, brightness: 1, alpha: 1).cgColor }
        gradients[1].colors = [UIColor.white.cgColor,
            UIColor(hue: hue, saturation: 1, brightness: 1, alpha: 1).cgColor]
        gradients[2].colors = [UIColor.black.cgColor,
            UIColor(hue: hue, saturation: saturation, brightness: 1, alpha: 1).cgColor]
    }

    @objc private func close() { dismiss(animated: true) }
}
