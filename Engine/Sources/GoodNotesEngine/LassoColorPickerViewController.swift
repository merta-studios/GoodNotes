import UIKit

// Self-contained color picker: three HSV gradient controls and a live preview.
// Unlike UIColorPickerViewController this UI belongs
// to the app and preserves the exact selected RGB color via the caller.
public final class LassoColorPickerViewController: UIViewController {
    public var onChange: ((UIColor) -> Void)?
    public var onClearColor: (() -> Void)?
    public var allowsClearColor = false { didSet { clearButton.isHidden = !allowsClearColor } }
    public var showsDoneButton = true { didSet { doneButton.isHidden = !showsDoneButton } }
    public var heading = "Lasso-Farbe" { didSet { titleLabel.text = heading } }
    private var hue: CGFloat = 0
    private var saturation: CGFloat = 1
    private var brightness: CGFloat = 1
    private let preview = UIView()
    private let hueSlider = UISlider()
    private let saturationSlider = UISlider()
    private let brightnessSlider = UISlider()
    private let titleLabel = UILabel()
    private let clearButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let gradients = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]

    public init(color: UIColor) {
        super.init(nibName: nil, bundle: nil)
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        modalPresentationStyle = .formSheet
        preferredContentSize = CGSize(width: 370, height: 360)
    }
    public required init?(coder: NSCoder) { fatalError("Use init(color:)") }

    public override func viewDidLoad() {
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

    public override func viewDidLayoutSubviews() {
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
        hue = CGFloat(hueSlider.value)
        saturation = CGFloat(saturationSlider.value)
        brightness = CGFloat(brightnessSlider.value)
        refresh()
        onChange?(UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1))
    }

    public func setColor(_ color: UIColor) {
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        guard isViewLoaded else { return }
        hueSlider.value = Float(hue)
        saturationSlider.value = Float(saturation)
        brightnessSlider.value = Float(brightness)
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
