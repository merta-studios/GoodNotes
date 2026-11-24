import UIKit

/// Full-screen diagnostics and render-quality dev menu. Starting capture
/// dismisses the panel so frame timing measures normal canvas interaction.
final class PerformanceDiagnosticsViewController: UIViewController {
    private let diagnostics: PerformanceDiagnostics
    private let contextProvider: () -> String
    private let initialQuality: RenderQualitySettings
    private var pendingQuality: RenderQualitySettings
    private var appliedQuality: RenderQualitySettings

    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onVisibilityChange: ((Bool) -> Void)?
    var onQualityChange: ((RenderQualitySettings) -> Void)?

    private let heading = UILabel()
    private let instructions = UILabel()
    private let status = UILabel()
    private let qualityPanel = UIView()
    private let qualityHeading = UILabel()
    private let qualityHint = UILabel()
    private let pointLabel = UILabel()
    private let pointValue = UILabel()
    private let grainLabel = UILabel()
    private let grainValue = UILabel()
    private let tileLabel = UILabel()
    private let tileValue = UILabel()
    private let qualityResult = UILabel()
    private let pointSlider = UISlider()
    private let grainSlider = UISlider()
    private let tileSlider = UISlider()
    private let resetQualityButton = UIButton(type: .system)
    private let values = UITextView()
    private let primaryButton = UIButton(type: .system)
    private let restartButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private var refreshTimer: Timer?
    private var pendingSliderEdit = false

    init(diagnostics: PerformanceDiagnostics,
         contextProvider: @escaping () -> String,
         renderQuality: RenderQualitySettings) {
        self.diagnostics = diagnostics
        self.contextProvider = contextProvider
        self.initialQuality = renderQuality
        self.pendingQuality = renderQuality
        self.appliedQuality = renderQuality
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("Use init(diagnostics:contextProvider:renderQuality:)") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        heading.text = "Performance-Dev-Menü"
        heading.font = AppTheme.futuraDemi(25)
        heading.textColor = .white
        view.addSubview(heading)

        instructions.text = "Regler verändern nur die Anzeige, nie gespeicherte Samples. Vergleiche dichte natürliche Kritzeleien und Stiftstile sowie Zeichnen, Pan/Pinch, Radieren und Lasso; ändere pro Test nur einen Regler."
        instructions.font = AppTheme.futuraDemi(14)
        instructions.textColor = UIColor(white: 0.82, alpha: 1)
        instructions.numberOfLines = 3
        view.addSubview(instructions)

        status.font = AppTheme.futuraDemi(13)
        status.textColor = .white
        status.numberOfLines = 1
        view.addSubview(status)

        configureQualityPanel()

        values.backgroundColor = .black
        values.textColor = .white
        values.font = AppTheme.futuraDemi(11)
        values.isEditable = false
        values.isSelectable = true
        values.isScrollEnabled = true
        values.alwaysBounceVertical = true
        values.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 12, right: 8)
        values.layer.borderColor = UIColor(white: 0.42, alpha: 1).cgColor
        values.layer.borderWidth = 1
        values.layer.cornerRadius = 10
        view.addSubview(values)

        configureButton(closeButton, title: "Schließen", filled: false)
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(closeButton)

        configureButton(primaryButton, title: "Diagnose starten", filled: true)
        primaryButton.addTarget(self, action: #selector(primaryAction), for: .touchUpInside)
        view.addSubview(primaryButton)

        configureButton(restartButton, title: "Neue Diagnose starten", filled: false)
        restartButton.addTarget(self, action: #selector(startNewSession), for: .touchUpInside)
        view.addSubview(restartButton)

        refreshContents()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onVisibilityChange?(true)
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.refreshContents()
        }
        if let refreshTimer { RunLoop.main.add(refreshTimer, forMode: .common) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        refreshTimer?.invalidate()
        refreshTimer = nil
        onVisibilityChange?(false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaInsets
        let horizontal: CGFloat = 22
        heading.frame = CGRect(x: horizontal, y: safe.top + 13,
                               width: max(120, view.bounds.width - 190), height: 34)
        closeButton.frame = CGRect(x: view.bounds.width - 132, y: safe.top + 8,
                                   width: 110, height: 42)
        instructions.frame = CGRect(x: horizontal, y: heading.frame.maxY + 7,
            width: view.bounds.width - horizontal * 2, height: 56)
        status.frame = CGRect(x: horizontal, y: instructions.frame.maxY + 6,
                              width: view.bounds.width - horizontal * 2, height: 22)

        qualityPanel.frame = CGRect(x: horizontal, y: status.frame.maxY + 8,
            width: view.bounds.width - horizontal * 2, height: 242)
        layoutQualityPanel()

        let bottom = view.bounds.height - safe.bottom
        primaryButton.frame = CGRect(x: horizontal, y: bottom - 64,
            width: view.bounds.width - horizontal * 2, height: 50)
        if restartButton.isHidden {
            restartButton.frame = .zero
        } else {
            restartButton.frame = CGRect(x: horizontal, y: primaryButton.frame.minY - 55,
                width: view.bounds.width - horizontal * 2, height: 46)
        }
        let valuesBottom = restartButton.isHidden
            ? primaryButton.frame.minY - 12 : restartButton.frame.minY - 10
        let valuesTop = qualityPanel.frame.maxY + 10
        values.frame = CGRect(x: horizontal, y: valuesTop,
                              width: view.bounds.width - horizontal * 2,
                              height: max(100, valuesBottom - valuesTop))
    }

    private func configureQualityPanel() {
        qualityPanel.backgroundColor = UIColor(white: 0.055, alpha: 1)
        qualityPanel.layer.borderColor = UIColor(white: 0.42, alpha: 1).cgColor
        qualityPanel.layer.borderWidth = 1
        qualityPanel.layer.cornerRadius = 12
        view.addSubview(qualityPanel)

        qualityHeading.text = "RENDERQUALITÄT · NUR DARSTELLUNG"
        qualityHeading.font = AppTheme.futuraDemi(13)
        qualityHeading.textColor = .white
        qualityPanel.addSubview(qualityHeading)

        qualityHint.text = "100% = Referenz; weniger = weniger Renderarbeit. Originaldaten bleiben vollständig."
        qualityHint.font = AppTheme.futuraDemi(11)
        qualityHint.textColor = UIColor(white: 0.75, alpha: 1)
        qualityHint.numberOfLines = 1
        qualityPanel.addSubview(qualityHint)

        configureSlider(pointSlider, minimum: 25, title: "Punkt-/Kurvendetail")
        configureSlider(grainSlider, minimum: 10, title: "Bleistift-Kornmenge")
        configureSlider(tileSlider, minimum: 50, title: "Tile-Pixelauflösung")
        pointSlider.addTarget(self, action: #selector(qualityValueChanged(_:)), for: .valueChanged)
        grainSlider.addTarget(self, action: #selector(qualityValueChanged(_:)), for: .valueChanged)
        tileSlider.addTarget(self, action: #selector(qualityValueChanged(_:)), for: .valueChanged)
        for slider in [pointSlider, grainSlider, tileSlider] {
            slider.addTarget(self, action: #selector(qualityEditingEnded(_:)), for: .touchUpInside)
            slider.addTarget(self, action: #selector(qualityEditingEnded(_:)), for: .touchUpOutside)
            slider.addTarget(self, action: #selector(qualityEditingEnded(_:)), for: .touchCancel)
        }

        configureQualityRowLabel(pointLabel)
        configureQualityRowLabel(grainLabel)
        configureQualityRowLabel(tileLabel)
        configureQualityValue(pointValue)
        configureQualityValue(grainValue)
        configureQualityValue(tileValue)
        qualityPanel.addSubview(pointLabel)
        qualityPanel.addSubview(pointValue)
        qualityPanel.addSubview(grainLabel)
        qualityPanel.addSubview(grainValue)
        qualityPanel.addSubview(tileLabel)
        qualityPanel.addSubview(tileValue)
        qualityPanel.addSubview(pointSlider)
        qualityPanel.addSubview(grainSlider)
        qualityPanel.addSubview(tileSlider)

        resetQualityButton.setTitle("100%", for: .normal)
        resetQualityButton.titleLabel?.font = AppTheme.futuraDemi(12)
        resetQualityButton.setTitleColor(.white, for: .normal)
        resetQualityButton.backgroundColor = UIColor(white: 0.15, alpha: 1)
        resetQualityButton.layer.cornerRadius = 8
        resetQualityButton.accessibilityLabel = "Renderqualität auf 100 Prozent zurücksetzen"
        resetQualityButton.addTarget(self, action: #selector(resetQuality), for: .touchUpInside)
        qualityPanel.addSubview(resetQualityButton)

        qualityResult.font = AppTheme.futuraDemi(10)
        qualityResult.textColor = UIColor(white: 0.88, alpha: 1)
        qualityResult.numberOfLines = 2
        qualityPanel.addSubview(qualityResult)

        setSliderValues(initialQuality)
    }

    private func configureSlider(_ slider: UISlider, minimum: Float, title: String) {
        slider.minimumValue = minimum
        slider.maximumValue = 100
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor(white: 0.36, alpha: 1)
        slider.thumbTintColor = .white
        slider.isContinuous = true
        slider.accessibilityLabel = title
        slider.accessibilityHint = "100 Prozent ist die Referenzqualität; kleinere Werte reduzieren nur die sichtbare Renderarbeit."
    }

    private func configureQualityRowLabel(_ label: UILabel) {
        label.font = AppTheme.futuraDemi(12)
        label.textColor = UIColor(white: 0.90, alpha: 1)
    }

    private func configureQualityValue(_ label: UILabel) {
        label.font = AppTheme.futuraDemi(12)
        label.textColor = .white
        label.textAlignment = .right
    }

    private func layoutQualityPanel() {
        let width = qualityPanel.bounds.width
        qualityHeading.frame = CGRect(x: 12, y: 9, width: width - 112, height: 19)
        resetQualityButton.frame = CGRect(x: width - 78, y: 5, width: 64, height: 27)
        qualityHint.frame = CGRect(x: 12, y: 29, width: width - 24, height: 16)

        let rows: [(UILabel, UILabel, UISlider, CGFloat)] = [
            (pointLabel, pointValue, pointSlider, 49),
            (grainLabel, grainValue, grainSlider, 99),
            (tileLabel, tileValue, tileSlider, 149)
        ]
        for (label, value, slider, top) in rows {
            label.frame = CGRect(x: 12, y: top, width: width - 86, height: 18)
            value.frame = CGRect(x: width - 67, y: top, width: 55, height: 18)
            slider.frame = CGRect(x: 10, y: top + 18, width: width - 20, height: 27)
        }
        qualityResult.frame = CGRect(x: 12, y: 198, width: width - 24, height: 37)
    }

    private func setSliderValues(_ quality: RenderQualitySettings) {
        pointSlider.setValue(Float(quality.pointDetailPercent), animated: false)
        grainSlider.setValue(Float(quality.pencilGrainPercent), animated: false)
        tileSlider.setValue(Float(quality.tileResolutionPercent), animated: false)
        pendingQuality = quality
        updateValueLabels()
    }

    private func qualityFromSliders() -> RenderQualitySettings {
        RenderQualitySettings(
            pointDetailPercent: Int(pointSlider.value.rounded()),
            pencilGrainPercent: Int(grainSlider.value.rounded()),
            tileResolutionPercent: Int(tileSlider.value.rounded()))
    }

    private func updateValueLabels() {
        pointValue.text = "\(pendingQuality.pointDetailPercent)%"
        grainValue.text = "\(pendingQuality.pencilGrainPercent)%"
        tileValue.text = "\(pendingQuality.tileResolutionPercent)%"
    }

    private func configureButton(_ button: UIButton, title: String, filled: Bool) {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = AppTheme.futuraDemi(16)
        button.layer.cornerRadius = 11
        button.layer.borderWidth = filled ? 0 : 1
        button.layer.borderColor = UIColor(white: 0.72, alpha: 1).cgColor
        button.backgroundColor = filled ? .white : UIColor(white: 0.08, alpha: 1)
        button.setTitleColor(filled ? .black : .white, for: .normal)
        button.accessibilityLabel = title
    }

    private func refreshContents() {
        status.text = diagnostics.isRecording ? "●  AUFZEICHNUNG LÄUFT" :
            diagnostics.hasSession ? "MESSUNG BEENDET" : "BEREIT ZUR MESSUNG"
        status.textColor = diagnostics.isRecording ? UIColor(red: 1, green: 0.38, blue: 0.34, alpha: 1) : .white
        values.text = diagnostics.liveSummary(context: contextProvider())
        refreshQualityResult()
        if diagnostics.isRecording {
            primaryButton.setTitle("Stoppen & Teilen", for: .normal)
            primaryButton.accessibilityLabel = "Diagnose stoppen und Bericht teilen"
            restartButton.isHidden = true
        } else if diagnostics.hasSession {
            primaryButton.setTitle("Bericht Teilen", for: .normal)
            primaryButton.accessibilityLabel = "Diagnosebericht teilen"
            restartButton.isHidden = false
        } else {
            primaryButton.setTitle("Diagnose starten", for: .normal)
            primaryButton.accessibilityLabel = "Diagnose starten"
            restartButton.isHidden = true
        }
        view.setNeedsLayout()
    }

    private func refreshQualityResult() {
        if pendingSliderEdit {
            qualityResult.text = "Reglerwert wird beim Loslassen übernommen. Danach Canvas schließen und mindestens 1 Sekunde messen."
            return
        }
        qualityResult.text = "\(appliedQuality.shortDescription)\n\(diagnostics.qualityStatus(for: appliedQuality))"
    }

    private func applyPendingQuality() {
        guard pendingSliderEdit else { return }
        let quality = qualityFromSliders()
        pendingQuality = quality
        updateValueLabels()
        pendingSliderEdit = false
        guard quality != appliedQuality else {
            refreshQualityResult()
            return
        }
        appliedQuality = quality
        onQualityChange?(quality)
        refreshQualityResult()
    }

    @objc private func qualityValueChanged(_ slider: UISlider) {
        let step: Float = 5
        slider.setValue((slider.value / step).rounded() * step, animated: false)
        pendingQuality = qualityFromSliders()
        pendingSliderEdit = pendingQuality != appliedQuality
        updateValueLabels()
        refreshQualityResult()
    }

    @objc private func qualityEditingEnded(_ slider: UISlider) {
        applyPendingQuality()
    }

    @objc private func resetQuality() {
        setSliderValues(.default)
        pendingSliderEdit = pendingQuality != appliedQuality
        applyPendingQuality()
    }

    @objc private func primaryAction() {
        applyPendingQuality()
        if diagnostics.isRecording {
            onStop?()
            refreshContents()
            shareReport()
        } else if diagnostics.hasSession {
            shareReport()
        } else {
            onStart?()
            dismiss(animated: true)
        }
    }

    @objc private func startNewSession() {
        applyPendingQuality()
        onStart?()
        dismiss(animated: true)
    }

    private func shareReport() {
        let report = diagnostics.report(context: contextProvider())
        let activity = UIActivityViewController(activityItems: [report], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = primaryButton
        activity.popoverPresentationController?.sourceRect = primaryButton.bounds
        present(activity, animated: true)
    }

    @objc private func close() {
        applyPendingQuality()
        dismiss(animated: true)
    }
}
