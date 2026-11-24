import UIKit

/// Full-screen, black diagnosis window. Starting capture dismisses this panel
/// so the user can reproduce normal canvas work without a modal on top.
final class PerformanceDiagnosticsViewController: UIViewController {
    private let diagnostics: PerformanceDiagnostics
    private let contextProvider: () -> String
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onVisibilityChange: ((Bool) -> Void)?

    private let heading = UILabel()
    private let instructions = UILabel()
    private let status = UILabel()
    private let values = UITextView()
    private let primaryButton = UIButton(type: .system)
    private let restartButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private var refreshTimer: Timer?

    init(diagnostics: PerformanceDiagnostics, contextProvider: @escaping () -> String) {
        self.diagnostics = diagnostics
        self.contextProvider = contextProvider
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("Use init(diagnostics:contextProvider:)") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        heading.text = "Diagnosemodus"
        heading.font = AppTheme.futuraDemi(25)
        heading.textColor = .white
        view.addSubview(heading)

        instructions.text = "Starte die Messung, schließe dieses Fenster und benutze die App wie üblich: schreiben, radieren, verschieben und zoomen. Öffne danach oben rechts „…“ und wähle „Stoppen & Teilen“."
        instructions.font = AppTheme.futuraDemi(15)
        instructions.textColor = UIColor(white: 0.82, alpha: 1)
        instructions.numberOfLines = 0
        view.addSubview(instructions)

        status.font = AppTheme.futuraDemi(13)
        status.textColor = .white
        status.numberOfLines = 1
        view.addSubview(status)

        values.backgroundColor = .black
        values.textColor = .white
        values.font = AppTheme.futuraDemi(12)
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
        instructions.frame = CGRect(x: horizontal, y: heading.frame.maxY + 10,
            width: view.bounds.width - horizontal * 2, height: 66)
        status.frame = CGRect(x: horizontal, y: instructions.frame.maxY + 8,
                              width: view.bounds.width - horizontal * 2, height: 22)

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
        let valuesTop = status.frame.maxY + 10
        values.frame = CGRect(x: horizontal, y: valuesTop,
                              width: view.bounds.width - horizontal * 2,
                              height: max(120, valuesBottom - valuesTop))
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

    @objc private func primaryAction() {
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
        dismiss(animated: true)
    }
}
