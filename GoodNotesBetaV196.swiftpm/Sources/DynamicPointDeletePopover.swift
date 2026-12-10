import UIKit

/// V100 (#8): App-style speech-bubble popover hosted inside `AccessoryBubble` directly
/// above a tapped Dynamic Curve / Dynamic Elbow control point, replacing the centered
/// `UIAlertController`. Shows "Möchtest du diesen Punkt entfernen?" with side-by-side
/// whole-button animated "Ja" and "Nein" options.
final class DynamicPointDeletePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onConfirmDelete: (() -> Void)?
    var onCancelDelete: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private let messageLabel = UILabel()
    private let yesButton = AccessoryButton(frame: .zero)
    private let noButton = AccessoryButton(frame: .zero)
    private var resolved = false

    init() {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 266, height: 112)
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        messageLabel.text = "Möchtest du diesen Punkt entfernen?"
        messageLabel.font = AppTheme.futuraDemi(14.5)
        messageLabel.textColor = AppTheme.ink
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 2
        view.addSubview(messageLabel)

        configureChoice(yesButton, title: "Ja", destructive: true, action: #selector(tappedYes))
        configureChoice(noButton, title: "Nein", destructive: false, action: #selector(tappedNo))
        view.addSubview(yesButton)
        view.addSubview(noButton)
    }

    private func configureChoice(_ button: AccessoryButton,
                                 title: String,
                                 destructive: Bool,
                                 action: Selector) {
        button.animatePressScale = true
        if destructive {
            button.restingColor = UIColor.systemRed.withAlphaComponent(0.14)
            button.hoverSurfaceColor = UIColor.systemRed.withAlphaComponent(0.22)
            button.pressedSurfaceColor = UIColor.systemRed.withAlphaComponent(0.32)
            button.setTitleColor(.systemRed, for: .normal)
        } else {
            button.restingColor = AppTheme.modeRest
            button.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
            button.pressedSurfaceColor = AppTheme.pressed
            button.setTitleColor(AppTheme.ink, for: .normal)
        }
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = AppTheme.futuraDemi(15)
        button.layer.cornerRadius = 12
        button.layer.cornerCurve = .continuous
        button.addTarget(self, action: action, for: .touchUpInside)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleChoiceHover(_:)))
        button.addGestureRecognizer(hover)
    }

    @objc private func handleChoiceHover(_ recognizer: UIHoverGestureRecognizer) {
        guard let btn = recognizer.view as? AccessoryButton else { return }
        btn.isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 14
        let gap: CGFloat = 10
        messageLabel.frame = CGRect(x: pad, y: 12, width: w - pad * 2, height: 38)
        let btnW = (w - pad * 2 - gap) * 0.5
        let btnY: CGFloat = 58
        let btnH: CGFloat = 40
        yesButton.setRestingFrame(CGRect(x: pad, y: btnY, width: btnW, height: btnH))
        noButton.setRestingFrame(CGRect(x: pad + btnW + gap, y: btnY, width: btnW, height: btnH))
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !resolved {
            resolved = true
            onCancelDelete?()
        }
    }

    @objc private func tappedYes() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(yesButton, yesButton.wasPressedByPencil)
        onConfirmDelete?()
        onBubbleDismiss?()
    }

    @objc private func tappedNo() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(noButton, noButton.wasPressedByPencil)
        onCancelDelete?()
        onBubbleDismiss?()
    }
}

/// V170 (#12): App-style speech-bubble popover hosted inside `AccessoryBubble` when
/// tapping an interior table divider line (or an already-removed invisible divider) in
/// Table Resize mode. Asks whether to combine the two adjacent cells or restore the line.
final class TableDividerActionPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private let promptText: String
    private let messageLabel = UILabel()
    private let yesButton = AccessoryButton(frame: .zero)
    private let noButton = AccessoryButton(frame: .zero)
    private var resolved = false

    init(promptText: String) {
        self.promptText = promptText
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 288, height: 122)
    }

    required init?(coder: NSCoder) { fatalError("Use init(promptText:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        messageLabel.text = promptText
        messageLabel.font = AppTheme.futuraDemi(14.5)
        messageLabel.textColor = AppTheme.ink
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 2
        view.addSubview(messageLabel)

        configureChoice(yesButton, title: "Ja", accent: true, action: #selector(tappedYes))
        configureChoice(noButton, title: "Nein", accent: false, action: #selector(tappedNo))
        view.addSubview(yesButton)
        view.addSubview(noButton)
    }

    private func configureChoice(_ button: AccessoryButton,
                                 title: String,
                                 accent: Bool,
                                 action: Selector) {
        button.animatePressScale = true
        if accent {
            button.restingColor = AppTheme.penSelection.withAlphaComponent(0.16)
            button.hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.24)
            button.pressedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.34)
            button.setTitleColor(AppTheme.penSelection, for: .normal)
        } else {
            button.restingColor = AppTheme.modeRest
            button.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
            button.pressedSurfaceColor = AppTheme.pressed
            button.setTitleColor(AppTheme.ink, for: .normal)
        }
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = AppTheme.futuraDemi(15)
        button.layer.cornerRadius = 12
        button.layer.cornerCurve = .continuous
        button.addTarget(self, action: action, for: .touchUpInside)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleChoiceHover(_:)))
        button.addGestureRecognizer(hover)
    }

    @objc private func handleChoiceHover(_ recognizer: UIHoverGestureRecognizer) {
        guard let btn = recognizer.view as? AccessoryButton else { return }
        btn.isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 14
        let gap: CGFloat = 10
        messageLabel.frame = CGRect(x: pad, y: 12, width: w - pad * 2, height: 48)
        let btnW = (w - pad * 2 - gap) * 0.5
        let btnY: CGFloat = 68
        let btnH: CGFloat = 40
        yesButton.setRestingFrame(CGRect(x: pad, y: btnY, width: btnW, height: btnH))
        noButton.setRestingFrame(CGRect(x: pad + btnW + gap, y: btnY, width: btnW, height: btnH))
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !resolved {
            resolved = true
            onCancel?()
        }
    }

    @objc private func tappedYes() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(yesButton, yesButton.wasPressedByPencil)
        onConfirm?()
        onBubbleDismiss?()
    }

    @objc private func tappedNo() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(noButton, noButton.wasPressedByPencil)
        onCancel?()
        onBubbleDismiss?()
    }
}

/// V171 (#10/#14): App-style confirmation speech-bubble popover hosted inside `AccessoryBubble`
/// (replaces native `UIAlertController` for "Seite löschen" / "Seite leeren", with finger haptics).
final class BubbleConfirmPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private let titleText: String
    private let messageText: String?
    private let confirmTitle: String
    private let cancelTitle: String
    private let isDestructive: Bool

    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let cancelButton = AccessoryButton(frame: .zero)
    private let confirmButton = AccessoryButton(frame: .zero)
    private var resolved = false

    init(title: String,
         message: String? = nil,
         confirmTitle: String,
         cancelTitle: String = "Abbrechen",
         destructive: Bool = true) {
        self.titleText = title
        self.messageText = message
        self.confirmTitle = confirmTitle
        self.cancelTitle = cancelTitle
        self.isDestructive = destructive
        super.init(nibName: nil, bundle: nil)
        let h: CGFloat = (message?.isEmpty == false) ? 148 : 114
        preferredContentSize = CGSize(width: 296, height: h)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:message:confirmTitle:cancelTitle:destructive:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = titleText
        titleLabel.font = AppTheme.futuraDemi(15)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        view.addSubview(titleLabel)

        if let messageText, !messageText.isEmpty {
            messageLabel.text = messageText
            messageLabel.font = AppTheme.futuraMedium(12.5)
            messageLabel.textColor = AppTheme.muted
            messageLabel.textAlignment = .center
            messageLabel.numberOfLines = 2
            view.addSubview(messageLabel)
        } else {
            messageLabel.isHidden = true
        }

        configureChoice(cancelButton, title: cancelTitle, highlightedColor: nil, action: #selector(tappedCancel))
        configureChoice(
            confirmButton,
            title: confirmTitle,
            highlightedColor: isDestructive ? UIColor.systemRed : AppTheme.penSelection,
            action: #selector(tappedConfirm))
        view.addSubview(cancelButton)
        view.addSubview(confirmButton)
    }

    private func configureChoice(_ button: AccessoryButton,
                                 title: String,
                                 highlightedColor: UIColor?,
                                 action: Selector) {
        button.animatePressScale = true
        if let accent = highlightedColor {
            button.restingColor = accent.withAlphaComponent(0.15)
            button.hoverSurfaceColor = accent.withAlphaComponent(0.24)
            button.pressedSurfaceColor = accent.withAlphaComponent(0.34)
            button.setTitleColor(accent, for: .normal)
        } else {
            button.restingColor = AppTheme.modeRest
            button.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
            button.pressedSurfaceColor = AppTheme.pressed
            button.setTitleColor(AppTheme.ink, for: .normal)
        }
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = AppTheme.futuraDemi(14.5)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.8
        button.layer.cornerRadius = 12
        button.layer.cornerCurve = .continuous
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 14
        let gap: CGFloat = 10
        titleLabel.frame = CGRect(x: pad, y: 12, width: w - pad * 2, height: 40)
        let btnY: CGFloat
        if !messageLabel.isHidden {
            messageLabel.frame = CGRect(x: pad, y: 54, width: w - pad * 2, height: 32)
            btnY = 94
        } else {
            btnY = 60
        }
        let btnW = (w - pad * 2 - gap) * 0.5
        let btnH: CGFloat = 40
        cancelButton.setRestingFrame(CGRect(x: pad, y: btnY, width: btnW, height: btnH))
        confirmButton.setRestingFrame(CGRect(x: pad + btnW + gap, y: btnY, width: btnW, height: btnH))
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !resolved {
            resolved = true
            onCancel?()
        }
    }

    @objc private func tappedConfirm() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(confirmButton, confirmButton.wasPressedByPencil)
        onConfirm?()
        onBubbleDismiss?()
    }

    @objc private func tappedCancel() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(cancelButton, cancelButton.wasPressedByPencil)
        onCancel?()
        onBubbleDismiss?()
    }
}

/// V171 (#14): App-style text-input speech-bubble popover hosted inside `AccessoryBubble`
/// (replaces native `UIAlertController` for "Zur Gliederung hinzufügen" and "Gliederungspunkt umbenennen").
final class BubbleTextInputPopoverViewController: UIViewController, BubbleHostedPanel, UITextFieldDelegate {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onSave: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private let titleText: String
    private let placeholderText: String
    private let initialText: String?
    private let saveTitle: String
    private let cancelTitle: String

    private let titleLabel = UILabel()
    private let fieldContainer = UIView()
    private let textField = UITextField()
    private let cancelButton = AccessoryButton(frame: .zero)
    private let saveButton = AccessoryButton(frame: .zero)
    private var resolved = false

    init(title: String,
         placeholder: String = "Unbenannt",
         initialText: String? = nil,
         saveTitle: String = "Speichern",
         cancelTitle: String = "Abbrechen") {
        self.titleText = title
        self.placeholderText = placeholder
        self.initialText = initialText
        self.saveTitle = saveTitle
        self.cancelTitle = cancelTitle
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 296, height: 158)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:placeholder:initialText:saveTitle:cancelTitle:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = titleText
        titleLabel.font = AppTheme.futuraDemi(15.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8
        view.addSubview(titleLabel)

        fieldContainer.backgroundColor = AppTheme.modeRest
        fieldContainer.layer.cornerRadius = 12
        fieldContainer.layer.cornerCurve = .continuous
        fieldContainer.layer.borderWidth = 0.8
        fieldContainer.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        view.addSubview(fieldContainer)

        textField.delegate = self
        textField.placeholder = placeholderText
        textField.text = (initialText?.isEmpty == false) ? initialText : nil
        textField.font = AppTheme.futuraMedium(15)
        textField.textColor = AppTheme.ink
        textField.tintColor = AppTheme.penSelection
        textField.autocapitalizationType = .sentences
        textField.clearButtonMode = .whileEditing
        textField.returnKeyType = .done
        fieldContainer.addSubview(textField)

        cancelButton.animatePressScale = true
        cancelButton.restingColor = AppTheme.modeRest
        cancelButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        cancelButton.pressedSurfaceColor = AppTheme.pressed
        cancelButton.setTitle(cancelTitle, for: .normal)
        cancelButton.setTitleColor(AppTheme.ink, for: .normal)
        cancelButton.titleLabel?.font = AppTheme.futuraDemi(15)
        cancelButton.layer.cornerRadius = 12
        cancelButton.layer.cornerCurve = .continuous
        cancelButton.addTarget(self, action: #selector(tappedCancel), for: .touchUpInside)
        view.addSubview(cancelButton)

        saveButton.animatePressScale = true
        saveButton.restingColor = AppTheme.penSelection.withAlphaComponent(0.16)
        saveButton.hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.24)
        saveButton.pressedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.34)
        saveButton.setTitle(saveTitle, for: .normal)
        saveButton.setTitleColor(AppTheme.penSelection, for: .normal)
        saveButton.titleLabel?.font = AppTheme.futuraDemi(15)
        saveButton.layer.cornerRadius = 12
        saveButton.layer.cornerCurve = .continuous
        saveButton.addTarget(self, action: #selector(tappedSave), for: .touchUpInside)
        view.addSubview(saveButton)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        DispatchQueue.main.async { [weak self] in
            self?.textField.becomeFirstResponder()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if textField.isFirstResponder {
            textField.resignFirstResponder()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !resolved {
            resolved = true
            onCancel?()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 14
        let gap: CGFloat = 10
        titleLabel.frame = CGRect(x: pad, y: 12, width: w - pad * 2, height: 28)
        fieldContainer.frame = CGRect(x: pad, y: 48, width: w - pad * 2, height: 42)
        textField.frame = CGRect(x: 12, y: 2, width: max(40, fieldContainer.bounds.width - 24), height: 38)
        let btnW = (w - pad * 2 - gap) * 0.5
        let btnY: CGFloat = 104
        let btnH: CGFloat = 40
        cancelButton.setRestingFrame(CGRect(x: pad, y: btnY, width: btnW, height: btnH))
        saveButton.setRestingFrame(CGRect(x: pad + btnW + gap, y: btnY, width: btnW, height: btnH))
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        tappedSave()
        return true
    }

    @objc private func tappedSave() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(saveButton, saveButton.wasPressedByPencil)
        let raw = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        textField.resignFirstResponder()
        onSave?(raw)
        onBubbleDismiss?()
    }

    @objc private func tappedCancel() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(cancelButton, cancelButton.wasPressedByPencil)
        textField.resignFirstResponder()
        onCancel?()
        onBubbleDismiss?()
    }
}

/// V172 (#7) / V173 / V175: Popover opened when tapping the active Bar 1 tab or tab chevron.
/// Uses typical `RoundedActionButton` option rows in rounded groups with NO divider lines.
final class Bar1TabMenuPopoverViewController: UIViewController, BubbleHostedPanel, UITextFieldDelegate {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?
    var onLiveTitleChange: ((String) -> Void)?
    var onEditDocument: (() -> Void)?
    var onCloseOthers: (() -> Void)?

    private let initialTitle: String
    private let closeOthersEnabled: Bool
    private let titleField = UITextField()
    private let newWindowButton = RoundedActionButton(frame: .zero)
    private let editDocDivider = UIView()
    private let editDocButton = RoundedActionButton(frame: .zero)
    private let closeOthersButton = RoundedActionButton(frame: .zero)

    init(tabTitle: String, closeOthersEnabled: Bool = true) {
        self.initialTitle = tabTitle
        self.closeOthersEnabled = closeOthersEnabled
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 274, height: 222)
    }
    required init?(coder: NSCoder) { fatalError("Use init(tabTitle:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleField.text = initialTitle
        titleField.placeholder = "Dokumenttitel"
        titleField.font = AppTheme.futuraDemi(14.5)
        titleField.textColor = AppTheme.ink
        titleField.backgroundColor = AppTheme.hover
        titleField.layer.cornerRadius = 10
        titleField.layer.cornerCurve = .continuous
        titleField.layer.borderWidth = 0.7
        titleField.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        titleField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        titleField.leftViewMode = .always
        titleField.clearButtonMode = .whileEditing
        titleField.returnKeyType = .done
        titleField.autocapitalizationType = .sentences
        titleField.delegate = self
        titleField.addTarget(self, action: #selector(titleEditingChanged), for: .editingChanged)
        view.addSubview(titleField)

        newWindowButton.setLabel("In neuem Fenster öffnen")
        newWindowButton.setLeadingIcon(scaledBlattwerkIcon(
            "B01OpenInNewWindowGreen", fallbackSymbol: "macwindow.badge.plus", color: AppTheme.penSelection))
        newWindowButton.usesFullPillCorners = false
        newWindowButton.customCornerRadius = 20
        newWindowButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        newWindowButton.showsArrow = false
        newWindowButton.addTarget(self, action: #selector(tappedNewWindow), for: .touchUpInside)
        view.addSubview(newWindowButton)

        editDocButton.setLabel("Dokument bearbeiten")
        editDocButton.setLeadingIcon(scaledBlattwerkIcon(
            "G15SettingsGreen", fallbackSymbol: "slider.horizontal.3", color: AppTheme.penSelection))
        editDocButton.usesFullPillCorners = false
        editDocButton.customCornerRadius = 20
        editDocButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        editDocButton.showsArrow = false
        editDocButton.addTarget(self, action: #selector(tappedEditDocument), for: .touchUpInside)
        view.addSubview(editDocButton)

        // V182 (#10): Trennlinie zwischen „In neuem Fenster öffnen“ und „Dokument bearbeiten“.
        editDocDivider.backgroundColor = AppTheme.border
        editDocDivider.isUserInteractionEnabled = false
        view.addSubview(editDocDivider)

        closeOthersButton.setLabel("Andere Tabs schließen", destructive: true)
        closeOthersButton.setLeadingIcon(scaledBlattwerkIcon(
            "G08DeleteRed", fallbackSymbol: "xmark.circle", color: .systemRed))
        closeOthersButton.usesFullPillCorners = false
        closeOthersButton.customCornerRadius = 20
        closeOthersButton.layer.maskedCorners = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner,
            .layerMinXMaxYCorner, .layerMaxXMaxYCorner
        ]
        closeOthersButton.showsArrow = false
        closeOthersButton.isEnabled = closeOthersEnabled
        closeOthersButton.alpha = closeOthersEnabled ? 1.0 : 0.45
        closeOthersButton.accessibilityValue = closeOthersEnabled ? nil : "Keine weiteren Tabs offen"
        closeOthersButton.addTarget(self, action: #selector(tappedCloseOthers), for: .touchUpInside)
        view.addSubview(closeOthersButton)
    }

    private func scaledBlattwerkIcon(_ assetName: String, fallbackSymbol: String, color: UIColor) -> UIImage? {
        let size: CGFloat = 20
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: traitCollection) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 12
        let listW = max(60, w - pad * 2)
        let rowH: CGFloat = 44
        titleField.frame = CGRect(x: pad, y: 12, width: listW, height: 38)
        let g1Y: CGFloat = 60
        newWindowButton.setRestingFrame(CGRect(x: pad, y: g1Y, width: listW, height: rowH))
        editDocButton.setRestingFrame(CGRect(x: pad, y: g1Y + rowH, width: listW, height: rowH))
        // V191 (#11): Divider spans edge-to-edge across the actual option row.
        editDocDivider.frame = CGRect(x: pad, y: g1Y + rowH - 0.35, width: listW, height: 0.7)
        closeOthersButton.setRestingFrame(CGRect(x: pad, y: g1Y + rowH * 2 + 10, width: listW, height: rowH))
    }

    @objc private func titleEditingChanged() {
        let raw = titleField.text ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        onLiveTitleChange?(trimmed.isEmpty ? "Unbenannt" : raw)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        onBubbleDismiss?()
        return true
    }

    @objc private func tappedNewWindow() {
        titleField.resignFirstResponder()
        onFeedback?(newWindowButton, newWindowButton.wasPressedByPencil)
        onBubbleDismiss?()
    }

    @objc private func tappedEditDocument() {
        titleField.resignFirstResponder()
        onFeedback?(editDocButton, editDocButton.wasPressedByPencil)
        let editCallback = onEditDocument
        onBubbleDismiss?()
        editCallback?()
    }

    @objc private func tappedCloseOthers() {
        guard closeOthersEnabled else { return }
        titleField.resignFirstResponder()
        onFeedback?(closeOthersButton, closeOthersButton.wasPressedByPencil)
        let closeCallback = onCloseOthers
        onBubbleDismiss?()
        closeCallback?()
    }
}
