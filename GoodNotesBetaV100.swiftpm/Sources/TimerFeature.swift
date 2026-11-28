import UIKit

/// V100 (#13): Self-contained Zeitmesser (Timer & Stopwatch) state machine,
/// lifecycle persistence, History-Bar-matched floating bar, and native popover.

enum ZeitmesserMode: String, Codable, Equatable {
    case timer
    case stopwatch

    var title: String {
        switch self {
        case .timer: return "Timer"
        case .stopwatch: return "Stoppuhr"
        }
    }
}

enum ZeitmesserState: String, Codable, Equatable {
    case idle
    case running
    case paused
    case finished
}

final class TimerEngine {
    static let shared = TimerEngine()
    static let didChangeNotification = Notification.Name("GoodNotesZeitmesserDidChange")
    static let didFinishNotification = Notification.Name("GoodNotesZeitmesserDidFinish")

    static let maxSeconds: Int = 99 * 3600 + 59 * 60 + 59 // 99:59:59 (359,999 s)
    static let defaultTimerSeconds: Int = 30

    private enum Key {
        static let hasPersisted = "goodnotes.timer.hasPersisted"
        static let mode = "goodnotes.timer.mode"
        static let configuredSeconds = "goodnotes.timer.configuredSeconds"
        static let currentSeconds = "goodnotes.timer.currentSeconds"
    }

    private let defaults = UserDefaults.standard
    private var tickTimer: Timer?
    private var lastTickAnchor: CFAbsoluteTime = 0
    private var accumulatedFrac: Double = 0

    private(set) var mode: ZeitmesserMode = .timer
    private(set) var state: ZeitmesserState = .idle
    /// Configured duration for Timer mode (used by Reset and Fertig).
    private(set) var configuredSeconds: Int = defaultTimerSeconds
    /// Remaining seconds (Timer) or elapsed seconds (Stopwatch).
    private(set) var currentSeconds: Int = defaultTimerSeconds
    /// True when app launched with a previously active/paused session that must auto-show the bar.
    private(set) var shouldAutoShowOnLaunch = false

    var formattedDisplayTime: String {
        let clamped = max(0, min(Self.maxSeconds, currentSeconds))
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if mode == .stopwatch || h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    var canStart: Bool {
        switch mode {
        case .timer:
            return currentSeconds > 0
        case .stopwatch:
            return currentSeconds < Self.maxSeconds
        }
    }

    private init() {
        restorePersistedStateIfNeeded()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleAppLifecyclePause),
                       name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleAppLifecyclePause),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleAppLifecyclePause),
                       name: UIApplication.willTerminateNotification, object: nil)
    }

    func consumeAutoShowOnLaunch() -> Bool {
        let val = shouldAutoShowOnLaunch
        shouldAutoShowOnLaunch = false
        return val
    }

    func setMode(_ newMode: ZeitmesserMode) {
        guard mode != newMode, state != .running else { return }
        stopTicking()
        mode = newMode
        state = .idle
        if mode == .timer {
            currentSeconds = configuredSeconds
        } else {
            currentSeconds = 0
        }
        persistCurrentState()
        notifyChanged()
    }

    func setConfiguredTimer(hours: Int, minutes: Int, seconds: Int) {
        let h = max(0, min(99, hours))
        let m = max(0, min(59, minutes))
        let s = max(0, min(59, seconds))
        let total = min(Self.maxSeconds, h * 3600 + m * 60 + s)
        configuredSeconds = total
        if mode == .timer && state != .running {
            currentSeconds = total
            if state == .finished || state == .paused {
                state = .idle
            }
        }
        persistCurrentState()
        notifyChanged()
    }

    func addOneMinute() {
        guard mode == .timer, state == .idle else { return }
        let next = min(Self.maxSeconds, configuredSeconds + 60)
        configuredSeconds = next
        currentSeconds = next
        persistCurrentState()
        notifyChanged()
    }

    func startOrResume() {
        guard state == .idle || state == .paused else { return }
        guard canStart else { return }
        state = .running
        lastTickAnchor = CFAbsoluteTimeGetCurrent()
        accumulatedFrac = 0
        startTicking()
        persistCurrentState()
        notifyChanged()
    }

    func pause() {
        guard state == .running else { return }
        stopTicking()
        state = .paused
        persistCurrentState()
        notifyChanged()
    }

    func togglePlayPause() {
        switch state {
        case .idle, .paused:
            startOrResume()
        case .running:
            pause()
        case .finished:
            finishAcknowledge()
        }
    }

    func reset() {
        stopTicking()
        state = .idle
        currentSeconds = (mode == .timer) ? configuredSeconds : 0
        persistCurrentState()
        notifyChanged()
    }

    func finishAcknowledge() {
        reset()
    }

    private func startTicking() {
        stopTicking()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.handleTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func handleTick() {
        guard state == .running else {
            stopTicking()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let dt = max(0, now - lastTickAnchor)
        lastTickAnchor = now
        accumulatedFrac += dt
        let wholeSeconds = Int(floor(accumulatedFrac))
        guard wholeSeconds >= 1 else { return }
        accumulatedFrac -= Double(wholeSeconds)

        switch mode {
        case .timer:
            currentSeconds = max(0, currentSeconds - wholeSeconds)
            if currentSeconds <= 0 {
                currentSeconds = 0
                stopTicking()
                state = .finished
                persistCurrentState()
                notifyChanged()
                NotificationCenter.default.post(name: Self.didFinishNotification, object: self)
                return
            }
        case .stopwatch:
            currentSeconds = min(Self.maxSeconds, currentSeconds + wholeSeconds)
            if currentSeconds >= Self.maxSeconds {
                currentSeconds = Self.maxSeconds
                stopTicking()
                state = .finished
                persistCurrentState()
                notifyChanged()
                NotificationCenter.default.post(name: Self.didFinishNotification, object: self)
                return
            }
        }
        persistCurrentState()
        notifyChanged()
    }

    @objc private func handleAppLifecyclePause() {
        if state == .running {
            stopTicking()
            state = .paused
            notifyChanged()
        }
        persistCurrentState()
    }

    private func persistCurrentState() {
        // V100 (#13): Persist ONLY active (running -> auto-paused) or paused sessions.
        // Idle/setup and Finished states are NOT persisted so relaunch starts hidden & fresh.
        if state == .running || state == .paused {
            defaults.set(true, forKey: Key.hasPersisted)
            defaults.set(mode.rawValue, forKey: Key.mode)
            defaults.set(configuredSeconds, forKey: Key.configuredSeconds)
            defaults.set(currentSeconds, forKey: Key.currentSeconds)
        } else {
            defaults.removeObject(forKey: Key.hasPersisted)
            defaults.removeObject(forKey: Key.mode)
            defaults.removeObject(forKey: Key.configuredSeconds)
            defaults.removeObject(forKey: Key.currentSeconds)
        }
    }

    private func restorePersistedStateIfNeeded() {
        guard defaults.bool(forKey: Key.hasPersisted) else {
            mode = .timer
            state = .idle
            configuredSeconds = Self.defaultTimerSeconds
            currentSeconds = Self.defaultTimerSeconds
            shouldAutoShowOnLaunch = false
            return
        }
        let rawMode = defaults.string(forKey: Key.mode) ?? ZeitmesserMode.timer.rawValue
        mode = ZeitmesserMode(rawValue: rawMode) ?? .timer
        let cfg = defaults.object(forKey: Key.configuredSeconds) as? Int ?? Self.defaultTimerSeconds
        configuredSeconds = max(0, min(Self.maxSeconds, cfg))
        let cur = defaults.object(forKey: Key.currentSeconds) as? Int ?? configuredSeconds
        currentSeconds = max(0, min(Self.maxSeconds, cur))
        state = .paused
        shouldAutoShowOnLaunch = true
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

// MARK: - Whole-Button Animated Bar Controls

/// Reusable floating-bar action button with whole-button hover & press scaling (0.94×).
private final class TimerBarActionButton: AccessoryButton {
    let iconView = UIImageView()
    let primaryLabel = UILabel()
    let secondaryLabel = UILabel()

    enum ContentMode {
        case iconOnly
        case singleLabel
        case iconAndLabel
        case stackedLabels
    }

    var contentLayout: ContentMode = .iconOnly {
        didSet { setNeedsLayout() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        animatePressScale = true
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        primaryLabel.textAlignment = .center
        primaryLabel.isUserInteractionEnabled = false
        addSubview(primaryLabel)

        secondaryLabel.textAlignment = .center
        secondaryLabel.isUserInteractionEnabled = false
        addSubview(secondaryLabel)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        switch contentLayout {
        case .iconOnly:
            iconView.isHidden = false
            primaryLabel.isHidden = true
            secondaryLabel.isHidden = true
            let side = min(w, h) * 0.50
            iconView.frame = CGRect(x: (w - side) * 0.5, y: (h - side) * 0.5, width: side, height: side)
        case .singleLabel:
            iconView.isHidden = true
            primaryLabel.isHidden = false
            secondaryLabel.isHidden = true
            primaryLabel.frame = bounds.insetBy(dx: 6, dy: 0)
        case .iconAndLabel:
            iconView.isHidden = false
            primaryLabel.isHidden = false
            secondaryLabel.isHidden = true
            let iconSide: CGFloat = 15
            let gap: CGFloat = 5
            let textW = ceil(primaryLabel.sizeThatFits(CGSize(width: w, height: h)).width)
            let total = iconSide + gap + textW
            let startX = max(8, (w - total) * 0.5)
            iconView.frame = CGRect(x: startX, y: (h - iconSide) * 0.5, width: iconSide, height: iconSide)
            primaryLabel.frame = CGRect(x: startX + iconSide + gap, y: 0,
                                        width: min(w - startX - iconSide - gap - 6, textW + 2),
                                        height: h)
        case .stackedLabels:
            iconView.isHidden = true
            primaryLabel.isHidden = false
            secondaryLabel.isHidden = false
            // Small top caption ("Timer"/"Stoppuhr") + large bottom time ("00:30" / "00:00:00")
            secondaryLabel.frame = CGRect(x: 6, y: 3, width: w - 12, height: 12)
            primaryLabel.frame = CGRect(x: 6, y: 14, width: w - 12, height: h - 16)
        }
    }
}

// MARK: - Floating Zeitmesser Bar (matches HistoryBarView aesthetic & margins)

final class TimerBarView: UIView {
    var onSizeChanged: (() -> Void)?
    var onTimeButtonTapped: ((UIView, Bool) -> Void)?
    var onCloseTapped: ((Bool) -> Void)?
    var onActionFeedback: ((UIView, Bool) -> Void)?

    private let playPauseButton = TimerBarActionButton(frame: .zero)
    private let auxButton = TimerBarActionButton(frame: .zero)      // "+1 Min." or "Reset"
    private let timeButton = TimerBarActionButton(frame: .zero)     // "Timer"/"Stoppuhr" + readout
    private let closeButton = TimerBarActionButton(frame: .zero)    // "×"

    private let btnH: CGFloat = 38
    private let padH: CGFloat = 5
    private let gap: CGFloat = 5

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.surface
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = AppTheme.border.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowRadius = 9
        layer.shadowOffset = CGSize(width: 0, height: 3)

        playPauseButton.addTarget(self, action: #selector(playPauseTapped), for: .touchUpInside)
        addSubview(playPauseButton)

        auxButton.contentLayout = .singleLabel
        auxButton.restingColor = AppTheme.modeRest
        auxButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        auxButton.pressedSurfaceColor = AppTheme.pressed
        auxButton.primaryLabel.font = AppTheme.futuraDemi(13.5)
        auxButton.primaryLabel.textColor = .systemBlue
        auxButton.addTarget(self, action: #selector(auxTapped), for: .touchUpInside)
        addSubview(auxButton)

        timeButton.contentLayout = .stackedLabels
        timeButton.restingColor = AppTheme.modeRest
        timeButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        timeButton.pressedSurfaceColor = AppTheme.pressed
        timeButton.secondaryLabel.font = AppTheme.futuraDemi(9.5)
        timeButton.secondaryLabel.textColor = AppTheme.muted
        timeButton.primaryLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        timeButton.primaryLabel.textColor = AppTheme.ink
        timeButton.primaryLabel.adjustsFontSizeToFitWidth = true
        timeButton.primaryLabel.minimumScaleFactor = 0.8
        timeButton.addTarget(self, action: #selector(timeTapped), for: .touchUpInside)
        addSubview(timeButton)

        closeButton.contentLayout = .iconOnly
        closeButton.restingColor = .clear
        closeButton.hoverSurfaceColor = AppTheme.hover
        closeButton.pressedSurfaceColor = AppTheme.pressed
        closeButton.iconView.image = UIImage(
            systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        closeButton.iconView.tintColor = AppTheme.ink
        closeButton.accessibilityLabel = "Zeitmesser schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        NotificationCenter.default.addObserver(
            self, selector: #selector(syncFromEngine),
            name: TimerEngine.didChangeNotification, object: nil)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in
            view.layer.borderColor = AppTheme.border.cgColor
            view.syncFromEngine()
        }
        syncFromEngine()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Computes dynamic width strictly adapting to the active state & formatted time readout.
    func preferredWidth() -> CGFloat {
        let layout = computeMetrics()
        return layout.totalWidth
    }

    private struct LayoutMetrics {
        let playW: CGFloat
        let auxW: CGFloat
        let showAux: Bool
        let timeW: CGFloat
        let closeW: CGFloat
        let totalWidth: CGFloat
    }

    private func computeMetrics() -> LayoutMetrics {
        let engine = TimerEngine.shared
        let isFinished = (engine.state == .finished)
        let playW: CGFloat = isFinished ? 86 : btnH // Wider green "✓ Fertig" button when finished, square otherwise
        let showAux: Bool
        switch engine.state {
        case .idle:
            showAux = (engine.mode == .timer) // "+1 Min." in Timer idle only
        case .paused:
            showAux = true // "Reset" in both Timer & Stopwatch paused states
        case .running, .finished:
            showAux = false
        }
        let auxW: CGFloat = 76 // 2:1 proportion (76 × 38)
        let timeStr = engine.formattedDisplayTime
        let textW = ceil((timeStr as NSString).size(withAttributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        ]).width)
        let timeW: CGFloat = max(76, textW + 20)
        let closeW: CGFloat = 34

        var total = padH * 2 + playW + gap + timeW + gap + closeW
        if showAux { total += auxW + gap }
        return LayoutMetrics(playW: playW, auxW: auxW, showAux: showAux,
                             timeW: timeW, closeW: closeW, totalWidth: total)
    }

    @objc func syncFromEngine() {
        let engine = TimerEngine.shared
        let green = AppTheme.penSelection
        let greenHover = green.withAlphaComponent(0.88)
        let greenPressed = UIColor(red: 0.25, green: 0.50, blue: 0.30, alpha: 1)

        switch engine.state {
        case .idle, .paused:
            playPauseButton.contentLayout = .iconOnly
            playPauseButton.restingColor = green
            playPauseButton.hoverSurfaceColor = greenHover
            playPauseButton.pressedSurfaceColor = greenPressed
            playPauseButton.iconView.image = UIImage(
                systemName: "play.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
            playPauseButton.iconView.tintColor = .white
            playPauseButton.isEnabled = engine.canStart
            playPauseButton.alpha = engine.canStart ? 1.0 : 0.45
            playPauseButton.accessibilityLabel = "Starten"

        case .running:
            playPauseButton.contentLayout = .iconOnly
            playPauseButton.restingColor = AppTheme.modeRest
            playPauseButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
            playPauseButton.pressedSurfaceColor = AppTheme.pressed
            playPauseButton.iconView.image = UIImage(
                systemName: "pause.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
            playPauseButton.iconView.tintColor = AppTheme.ink
            playPauseButton.isEnabled = true
            playPauseButton.alpha = 1.0
            playPauseButton.accessibilityLabel = "Pausieren"

        case .finished:
            playPauseButton.contentLayout = .iconAndLabel
            playPauseButton.restingColor = green
            playPauseButton.hoverSurfaceColor = greenHover
            playPauseButton.pressedSurfaceColor = greenPressed
            playPauseButton.iconView.image = UIImage(
                systemName: "checkmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .bold))
            playPauseButton.iconView.tintColor = .white
            playPauseButton.primaryLabel.text = "Fertig"
            playPauseButton.primaryLabel.font = AppTheme.futuraDemi(14)
            playPauseButton.primaryLabel.textColor = .white
            playPauseButton.isEnabled = true
            playPauseButton.alpha = 1.0
            playPauseButton.accessibilityLabel = "Fertig"
        }

        let metrics = computeMetrics()
        auxButton.isHidden = !metrics.showAux
        if engine.state == .paused {
            auxButton.primaryLabel.text = "Reset"
            auxButton.accessibilityLabel = "Zurücksetzen"
        } else {
            auxButton.primaryLabel.text = "+1 Min."
            auxButton.accessibilityLabel = "1 Minute hinzufügen"
        }

        timeButton.secondaryLabel.text = engine.mode.title
        timeButton.primaryLabel.text = engine.formattedDisplayTime
        let timeTappable = (engine.state != .running)
        timeButton.isUserInteractionEnabled = timeTappable
        timeButton.isPencilHovered = timeTappable ? timeButton.isPencilHovered : false
        timeButton.accessibilityLabel = "\(engine.mode.title) \(engine.formattedDisplayTime)"

        setNeedsLayout()
        onSizeChanged?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        let m = computeMetrics()
        let y = (bounds.height - btnH) * 0.5
        var x = padH

        playPauseButton.setRestingFrame(CGRect(x: x, y: y, width: m.playW, height: btnH))
        x += m.playW + gap

        if m.showAux {
            auxButton.setRestingFrame(CGRect(x: x, y: y, width: m.auxW, height: btnH))
            x += m.auxW + gap
        }

        timeButton.setRestingFrame(CGRect(x: x, y: y, width: m.timeW, height: btnH))
        x += m.timeW + gap

        closeButton.setRestingFrame(CGRect(x: x, y: y, width: m.closeW, height: btnH))
    }

    @objc private func playPauseTapped() {
        onActionFeedback?(playPauseButton, playPauseButton.wasPressedByPencil)
        TimerEngine.shared.togglePlayPause()
    }

    @objc private func auxTapped() {
        onActionFeedback?(auxButton, auxButton.wasPressedByPencil)
        if TimerEngine.shared.state == .paused {
            TimerEngine.shared.reset()
        } else {
            TimerEngine.shared.addOneMinute()
        }
    }

    @objc private func timeTapped() {
        guard TimerEngine.shared.state != .running else { return }
        onTimeButtonTapped?(timeButton, timeButton.wasPressedByPencil)
    }

    @objc private func closeTapped() {
        onActionFeedback?(closeButton, closeButton.wasPressedByPencil)
        onCloseTapped?(closeButton.wasPressedByPencil)
    }
}

// MARK: - Zeitmesser Popover ("Timer" | "Stoppuhr" + Live Duration Picker)

final class TimerSettingsPopoverViewController: UIViewController, BubbleHostedPanel,
                                                 UIPickerViewDataSource, UIPickerViewDelegate {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let headerDivider = UIView()

    private let timerModeButton = AccessoryButton(frame: .zero)
    private let stopwatchModeButton = AccessoryButton(frame: .zero)

    private let pickerContainer = UIView()
    private let hoursCaption = UILabel()
    private let minutesCaption = UILabel()
    private let secondsCaption = UILabel()
    private let picker = UIPickerView()

    init() {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = computePreferredSize()
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    private func computePreferredSize() -> CGSize {
        let isTimer = (TimerEngine.shared.mode == .timer)
        return CGSize(width: 316, height: isTimer ? 310 : 126)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        heading.text = "Zeitmesser"
        heading.font = AppTheme.futuraDemi(20)
        heading.textColor = AppTheme.ink
        heading.textAlignment = .center
        view.addSubview(heading)

        close.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(close)

        headerDivider.backgroundColor = AppTheme.border
        view.addSubview(headerDivider)

        configureModeButton(timerModeButton, title: "Timer", action: #selector(selectTimerMode))
        configureModeButton(stopwatchModeButton, title: "Stoppuhr", action: #selector(selectStopwatchMode))
        view.addSubview(timerModeButton)
        view.addSubview(stopwatchModeButton)

        pickerContainer.backgroundColor = .clear
        view.addSubview(pickerContainer)

        for (lbl, title) in [(hoursCaption, "Std."), (minutesCaption, "Min."), (secondsCaption, "Sek.")] {
            lbl.text = title
            lbl.font = AppTheme.futuraDemi(12.5)
            lbl.textColor = AppTheme.muted
            lbl.textAlignment = .center
            pickerContainer.addSubview(lbl)
        }

        picker.dataSource = self
        picker.delegate = self
        pickerContainer.addSubview(picker)

        syncWheelsFromEngine(animated: false)
        applyModeVisuals()
    }

    private func configureModeButton(_ button: AccessoryButton, title: String, action: Selector) {
        button.restingColor = AppTheme.modeRest
        button.selectedSurfaceColor = AppTheme.penSelection
        button.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        button.pressedSurfaceColor = AppTheme.pressed
        button.animatePressScale = true
        button.layer.cornerRadius = 13
        button.layer.cornerCurve = .continuous
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = AppTheme.futuraDemi(15)
        button.addTarget(self, action: action, for: .touchUpInside)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleModeHover(_:)))
        button.addGestureRecognizer(hover)
    }

    @objc private func handleModeHover(_ recognizer: UIHoverGestureRecognizer) {
        guard let btn = recognizer.view as? AccessoryButton else { return }
        btn.isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }

    private func syncWheelsFromEngine(animated: Bool) {
        let total = TimerEngine.shared.configuredSeconds
        let h = min(99, total / 3600)
        let m = (total % 3600) / 60
        let s = total % 60
        picker.selectRow(h, inComponent: 0, animated: animated)
        picker.selectRow(m, inComponent: 1, animated: animated)
        picker.selectRow(s, inComponent: 2, animated: animated)
    }

    private func applyModeVisuals() {
        let isTimer = (TimerEngine.shared.mode == .timer)
        timerModeButton.isSelectedMode = isTimer
        stopwatchModeButton.isSelectedMode = !isTimer
        timerModeButton.setTitleColor(isTimer ? .white : AppTheme.ink, for: .normal)
        stopwatchModeButton.setTitleColor(!isTimer ? .white : AppTheme.ink, for: .normal)
        pickerContainer.isHidden = !isTimer
        preferredContentSize = computePreferredSize()
    }

    @objc private func selectTimerMode() {
        onFeedback?(timerModeButton, timerModeButton.wasPressedByPencil)
        guard TimerEngine.shared.mode != .timer else { return }
        TimerEngine.shared.setMode(.timer)
        syncWheelsFromEngine(animated: false)
        applyModeVisuals()
        view.setNeedsLayout()
        onBubbleSizeChange?()
    }

    @objc private func selectStopwatchMode() {
        onFeedback?(stopwatchModeButton, stopwatchModeButton.wasPressedByPencil)
        guard TimerEngine.shared.mode != .stopwatch else { return }
        TimerEngine.shared.setMode(.stopwatch)
        applyModeVisuals()
        view.setNeedsLayout()
        onBubbleSizeChange?()
    }

    @objc private func closeTapped() {
        close.feedback(in: view)
        onBubbleDismiss?()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        heading.frame = CGRect(x: 60, y: 16, width: max(80, w - 120), height: 32)
        close.frame = CGRect(x: w - 56, y: 11, width: 42, height: 42)
        headerDivider.frame = CGRect(x: 16, y: 60, width: w - 32, height: 1)

        let pad: CGFloat = 16
        let gap: CGFloat = 8
        let tabW = (w - pad * 2 - gap) * 0.5
        timerModeButton.setRestingFrame(CGRect(x: pad, y: 70, width: tabW, height: 42))
        stopwatchModeButton.setRestingFrame(CGRect(x: pad + tabW + gap, y: 70, width: tabW, height: 42))

        if !pickerContainer.isHidden {
            let top: CGFloat = 122
            let h = max(140, view.bounds.height - top - 8)
            pickerContainer.frame = CGRect(x: pad, y: top, width: w - pad * 2, height: h)
            let colW = pickerContainer.bounds.width / 3
            hoursCaption.frame = CGRect(x: 0, y: 0, width: colW, height: 18)
            minutesCaption.frame = CGRect(x: colW, y: 0, width: colW, height: 18)
            secondsCaption.frame = CGRect(x: colW * 2, y: 0, width: colW, height: 18)
            picker.frame = CGRect(x: 0, y: 18, width: pickerContainer.bounds.width,
                                  height: max(120, pickerContainer.bounds.height - 18))
        }
    }

    // MARK: UIPickerViewDataSource & UIPickerViewDelegate

    func numberOfComponents(in pickerView: UIPickerView) -> Int { 3 }

    func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
        component == 0 ? 100 : 60
    }

    func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat {
        max(60, (pickerView.bounds.width - 12) / 3)
    }

    func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat { 34 }

    func pickerView(_ pickerView: UIPickerView,
                    viewForRow row: Int,
                    forComponent component: Int,
                    reusing view: UIView?) -> UIView {
        let lbl = (view as? UILabel) ?? UILabel()
        lbl.textAlignment = .center
        lbl.font = UIFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        lbl.textColor = AppTheme.ink
        lbl.text = String(format: "%02d", row)
        return lbl
    }

    func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
        let h = pickerView.selectedRow(inComponent: 0)
        let m = pickerView.selectedRow(inComponent: 1)
        let s = pickerView.selectedRow(inComponent: 2)
        TimerEngine.shared.setConfiguredTimer(hours: h, minutes: m, seconds: s)
    }
}
