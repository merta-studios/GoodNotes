import UIKit

/// V100 (#13) / V101 (#8): Self-contained Zeitmesser (Timer & Stopwatch) state machine,
/// lifecycle persistence, History-Bar-matched floating bar with rolling Futura digits &
/// Blattwerk B01 icons, and native popover with Apple Pencil wheel haptics.

public enum ZeitmesserMode: String, Codable, Equatable {
    case timer
    case stopwatch

    public var title: String {
        switch self {
        case .timer: return "Timer"
        case .stopwatch: return "Stoppuhr"
        }
    }
}

public enum ZeitmesserState: String, Codable, Equatable {
    case idle
    case running
    case paused
    case finished
}

public final class TimerEngine {
    public static let shared = TimerEngine()
    public static let didChangeNotification = Notification.Name("GoodNotesZeitmesserDidChange")
    public static let didFinishNotification = Notification.Name("GoodNotesZeitmesserDidFinish")

    public static let maxSeconds: Int = 99 * 3600 + 59 * 60 + 59 // 99:59:59 (359,999 s)
    public static let defaultTimerSeconds: Int = 30

    private enum Key {
        static let hasPersisted = "goodnotes.timer.hasPersisted"
        static let mode = "goodnotes.timer.mode"
        static let configuredSeconds = "goodnotes.timer.configuredSeconds"
        static let currentSeconds = "goodnotes.timer.currentSeconds"
        static let wasRunning = "goodnotes.timer.wasRunning"
        static let savedTimestamp = "goodnotes.timer.savedTimestamp"
        static let pauseOnAppClose = "goodnotes.timer.pauseOnAppClose"
        static let pauseOnToolDeactivate = "goodnotes.timer.pauseOnToolDeactivate"
    }

    private let defaults = UserDefaults.standard
    private var tickTimer: Timer?
    private var lastTickAnchor: CFAbsoluteTime = 0
    private var accumulatedFrac: Double = 0

    public private(set) var mode: ZeitmesserMode = .timer
    public private(set) var state: ZeitmesserState = .idle
    /// Configured duration for Timer mode (used by Reset and Fertig).
    public private(set) var configuredSeconds: Int = defaultTimerSeconds
    /// Remaining seconds (Timer) or elapsed seconds (Stopwatch).
    public private(set) var currentSeconds: Int = defaultTimerSeconds
    /// True when app launched with a previously active/paused session that must auto-show the bar.
    public private(set) var shouldAutoShowOnLaunch = false
    /// V105 (#11): User-configurable pause rules (both default OFF, persisted in UserDefaults).
    public var pauseOnAppClose: Bool {
        get { defaults.bool(forKey: Key.pauseOnAppClose) }
        set {
            defaults.set(newValue, forKey: Key.pauseOnAppClose)
            notifyChanged()
        }
    }
    public var pauseOnToolDeactivate: Bool {
        get { defaults.bool(forKey: Key.pauseOnToolDeactivate) }
        set {
            defaults.set(newValue, forKey: Key.pauseOnToolDeactivate)
            notifyChanged()
        }
    }

    public var formattedDisplayTime: String {
        let clamped = max(0, min(Self.maxSeconds, currentSeconds))
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if mode == .stopwatch || h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public var canStart: Bool {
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
        nc.addObserver(self, selector: #selector(handleAppDidBecomeActive),
                       name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// V105 (#11): Called whenever the user hides/deactivates the Zeitmesser tool bar.
    public func handleToolDeactivated() {
        if pauseOnToolDeactivate && state == .running {
            pause()
        }
    }

    public func consumeAutoShowOnLaunch() -> Bool {
        let val = shouldAutoShowOnLaunch
        shouldAutoShowOnLaunch = false
        return val
    }

    public func setMode(_ newMode: ZeitmesserMode) {
        guard mode != newMode, state == .idle else { return }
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

    public func setConfiguredTimer(hours: Int, minutes: Int, seconds: Int) {
        let h = max(0, min(99, hours))
        let m = max(0, min(59, minutes))
        let s = max(0, min(59, seconds))
        let total = min(Self.maxSeconds, h * 3600 + m * 60 + s)
        configuredSeconds = total
        if mode == .timer && state == .idle {
            currentSeconds = total
        }
        persistCurrentState()
        notifyChanged()
    }

    public func addOneMinute() {
        guard mode == .timer, state == .idle else { return }
        let next = min(Self.maxSeconds, configuredSeconds + 60)
        configuredSeconds = next
        currentSeconds = next
        persistCurrentState()
        notifyChanged()
    }

    public func startOrResume() {
        guard state == .idle || state == .paused else { return }
        guard canStart else { return }
        state = .running
        lastTickAnchor = CFAbsoluteTimeGetCurrent()
        accumulatedFrac = 0
        startTicking()
        persistCurrentState()
        notifyChanged()
    }

    public func pause() {
        guard state == .running else { return }
        stopTicking()
        state = .paused
        persistCurrentState()
        notifyChanged()
    }

    public func togglePlayPause() {
        switch state {
        case .idle, .paused:
            startOrResume()
        case .running:
            pause()
        case .finished:
            finishAcknowledge()
        }
    }

    public func reset() {
        stopTicking()
        state = .idle
        currentSeconds = (mode == .timer) ? configuredSeconds : 0
        persistCurrentState()
        notifyChanged()
    }

    public func finishAcknowledge() {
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
            if pauseOnAppClose {
                stopTicking()
                state = .paused
                notifyChanged()
            } else {
                // Keep logically running across background/relaunch using wall-clock timestamp!
                stopTicking()
            }
        }
        persistCurrentState()
    }

    @objc private func handleAppDidBecomeActive() {
        guard state == .running else { return }
        if let savedTs = defaults.object(forKey: Key.savedTimestamp) as? Double, savedTs > 0 {
            let elapsed = max(0, Int(floor(Date().timeIntervalSince1970 - savedTs)))
            if elapsed > 0 {
                applyElapsedWallSeconds(elapsed)
            }
        }
        if state == .running {
            lastTickAnchor = CFAbsoluteTimeGetCurrent()
            accumulatedFrac = 0
            startTicking()
            persistCurrentState()
            notifyChanged()
        }
    }

    private func applyElapsedWallSeconds(_ elapsed: Int) {
        guard elapsed > 0 else { return }
        switch mode {
        case .timer:
            currentSeconds = max(0, currentSeconds - elapsed)
            if currentSeconds <= 0 {
                currentSeconds = 0
                stopTicking()
                state = .finished
                persistCurrentState()
                notifyChanged()
                NotificationCenter.default.post(name: Self.didFinishNotification, object: self)
            }
        case .stopwatch:
            currentSeconds = min(Self.maxSeconds, currentSeconds + elapsed)
            if currentSeconds >= Self.maxSeconds {
                currentSeconds = Self.maxSeconds
                stopTicking()
                state = .finished
                persistCurrentState()
                notifyChanged()
                NotificationCenter.default.post(name: Self.didFinishNotification, object: self)
            }
        }
    }

    private func persistCurrentState() {
        // Persist active (running/paused) sessions across restarts.
        if state == .running || state == .paused {
            defaults.set(true, forKey: Key.hasPersisted)
            defaults.set(mode.rawValue, forKey: Key.mode)
            defaults.set(configuredSeconds, forKey: Key.configuredSeconds)
            defaults.set(currentSeconds, forKey: Key.currentSeconds)
            defaults.set(state == .running && !pauseOnAppClose, forKey: Key.wasRunning)
            defaults.set(Date().timeIntervalSince1970, forKey: Key.savedTimestamp)
        } else {
            defaults.removeObject(forKey: Key.hasPersisted)
            defaults.removeObject(forKey: Key.mode)
            defaults.removeObject(forKey: Key.configuredSeconds)
            defaults.removeObject(forKey: Key.currentSeconds)
            defaults.removeObject(forKey: Key.wasRunning)
            defaults.removeObject(forKey: Key.savedTimestamp)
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
        let shouldContinueRunning = defaults.bool(forKey: Key.wasRunning) && !pauseOnAppClose
        if shouldContinueRunning {
            let savedTs = defaults.double(forKey: Key.savedTimestamp)
            let elapsed = savedTs > 0 ? max(0, Int(floor(Date().timeIntervalSince1970 - savedTs))) : 0
            state = .running
            applyElapsedWallSeconds(elapsed)
            if state == .running {
                lastTickAnchor = CFAbsoluteTimeGetCurrent()
                accumulatedFrac = 0
                startTicking()
            }
            shouldAutoShowOnLaunch = true
        } else {
            state = .paused
            shouldAutoShowOnLaunch = true
        }
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

// MARK: - Rolling App-Font Time Digits View (Clipped Vertically Inside Time Button)

/// V101 (#8): Renders time readouts in the app's Futura Demi font with per-character fixed
/// horizontal columns so digits never jitter and changing digits smoothly roll up (increasing)
/// or down (decreasing), clipped strictly within the label bounds.
private final class RollingTimeDigitsView: UIView {
    private let font: UIFont = AppTheme.futuraDemi(15.5)
    private var displayedText: String = ""
    private var slotLabels: [UILabel] = []
    private var digitWidth: CGFloat = 10
    private var colonWidth: CGFloat = 5

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        measureGlyphWidths()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in
            for lbl in view.slotLabels { lbl.textColor = AppTheme.ink }
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func measureGlyphWidths() {
        var maxDigit: CGFloat = 9
        for d in 0...9 {
            let w = ceil(("\(d)" as NSString).size(withAttributes: [.font: font]).width)
            if w > maxDigit { maxDigit = w }
        }
        digitWidth = maxDigit + 0.5
        colonWidth = ceil((":" as NSString).size(withAttributes: [.font: font]).width) + 1.0
    }

    func preferredWidth(for text: String) -> CGFloat {
        var total: CGFloat = 0
        for ch in text {
            total += (ch == ":") ? colonWidth : digitWidth
        }
        return ceil(total)
    }

    func setText(_ newText: String, rollUp: Bool, animated: Bool) {
        guard newText != displayedText else { return }
        let oldChars = Array(displayedText)
        let newChars = Array(newText)
        displayedText = newText

        if !animated || oldChars.count != newChars.count || bounds.height < 4 || window == nil {
            rebuildSlots(for: newChars)
            return
        }

        // Same character count: animate ONLY slots whose character actually changed!
        let h = bounds.height
        let travel: CGFloat = max(14, h * 0.92)
        // Increasing (rollUp == true): old rolls UP (-travel), new enters from BELOW (+travel).
        // Decreasing (rollUp == false): old rolls DOWN (+travel), new enters from ABOVE (-travel).
        let incomingOffset: CGFloat = rollUp ? travel : -travel
        let outgoingOffset: CGFloat = rollUp ? -travel : travel

        for i in newChars.indices where i < slotLabels.count {
            let newStr = String(newChars[i])
            guard oldChars[i] != newChars[i] else { continue }
            let liveLabel = slotLabels[i]
            let restFrame = liveLabel.frame

            // Spawn outgoing ghost label that rolls away and removes itself.
            let ghost = UILabel(frame: restFrame)
            ghost.font = font
            ghost.textAlignment = .center
            ghost.textColor = AppTheme.ink
            ghost.text = String(oldChars[i])
            ghost.isUserInteractionEnabled = false
            addSubview(ghost)

            liveLabel.layer.removeAllAnimations()
            liveLabel.text = newStr
            liveLabel.frame = restFrame.offsetBy(dx: 0, dy: incomingOffset)
            liveLabel.alpha = 0.2

            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.25,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                ghost.frame = restFrame.offsetBy(dx: 0, dy: outgoingOffset)
                ghost.alpha = 0
                liveLabel.frame = restFrame
                liveLabel.alpha = 1
            } completion: { _ in
                ghost.removeFromSuperview()
            }
        }
    }

    private func rebuildSlots(for chars: [Character]) {
        for sub in subviews { sub.removeFromSuperview() }
        slotLabels.removeAll(keepingCapacity: true)
        for ch in chars {
            let lbl = UILabel()
            lbl.font = font
            lbl.textAlignment = .center
            lbl.textColor = AppTheme.ink
            lbl.text = String(ch)
            lbl.isUserInteractionEnabled = false
            addSubview(lbl)
            slotLabels.append(lbl)
        }
        layoutSlots()
    }

    private func layoutSlots() {
        guard !slotLabels.isEmpty, bounds.width > 1, bounds.height > 1 else { return }
        let total = preferredWidth(for: displayedText)
        var x = (bounds.width - total) * 0.5
        let h = bounds.height
        for lbl in slotLabels {
            let w = (lbl.text == ":") ? colonWidth : digitWidth
            lbl.frame = CGRect(x: x, y: 0, width: w, height: h)
            x += w
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutSlots()
    }
}

// MARK: - Whole-Button Animated Bar Controls

/// Reusable floating-bar action button with whole-button hover & press scaling (0.94×).
private final class TimerBarActionButton: AccessoryButton {
    let iconView = UIImageView()
    let primaryLabel = UILabel()
    let secondaryLabel = UILabel()
    let rollingDigits = RollingTimeDigitsView(frame: .zero)
    var customIconSide: CGFloat? { didSet { setNeedsLayout() } }

    enum ContentMode {
        case iconOnly
        case singleLabel
        case iconAndLabel
        case stackedRollingTime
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

        rollingDigits.isHidden = true
        addSubview(rollingDigits)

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
            rollingDigits.isHidden = true
            let side = customIconSide ?? (min(w, h) * 0.56)
            iconView.frame = CGRect(x: (w - side) * 0.5, y: (h - side) * 0.5, width: side, height: side)
        case .singleLabel:
            iconView.isHidden = true
            primaryLabel.isHidden = false
            secondaryLabel.isHidden = true
            rollingDigits.isHidden = true
            primaryLabel.frame = bounds.insetBy(dx: 6, dy: 0)
        case .iconAndLabel:
            iconView.isHidden = false
            primaryLabel.isHidden = false
            secondaryLabel.isHidden = true
            rollingDigits.isHidden = true
            let iconSide: CGFloat = 15
            let gap: CGFloat = 5
            let textW = ceil(primaryLabel.sizeThatFits(CGSize(width: w, height: h)).width)
            let total = iconSide + gap + textW
            let startX = max(8, (w - total) * 0.5)
            iconView.frame = CGRect(x: startX, y: (h - iconSide) * 0.5, width: iconSide, height: iconSide)
            primaryLabel.frame = CGRect(x: startX + iconSide + gap, y: 0,
                                        width: min(w - startX - iconSide - gap - 6, textW + 2),
                                        height: h)
        case .stackedRollingTime:
            iconView.isHidden = true
            primaryLabel.isHidden = true
            secondaryLabel.isHidden = false
            rollingDigits.isHidden = false
            // Small top caption ("Timer"/"Stoppuhr") + rolling Futura time clipped inside the button
            secondaryLabel.frame = CGRect(x: 5, y: 2.5, width: w - 10, height: 11.5)
            rollingDigits.frame = CGRect(x: 4, y: 14, width: w - 8, height: max(18, h - 16))
        }
    }
}

// MARK: - Floating Zeitmesser Bar (matches HistoryBarView aesthetic & exact symmetric margins)

public final class TimerBarView: UIView {
    public var onSizeChanged: (() -> Void)?
    public var onTimeButtonTapped: ((UIView, Bool) -> Void)?
    public var onCloseTapped: ((Bool) -> Void)?
    public var onActionFeedback: ((UIView, Bool) -> Void)?
    public var onPlayStarted: (() -> Void)?

    private let playPauseButton = TimerBarActionButton(frame: .zero)
    private let auxButton = TimerBarActionButton(frame: .zero)      // "+1 Min." or "Reset"
    private let timeButton = TimerBarActionButton(frame: .zero)     // "Timer"/"Stoppuhr" + rolling readout
    private let closeButton = TimerBarActionButton(frame: .zero)    // "×" (`B01CloseGreen`)

    // V102 (#8): Exact symmetric 6 pt inset around ALL 4 sides of the 50 pt bar (38×38 square
    // outer buttons -> top/bottom = (50 - 38)/2 = 6 pt == left/right padEdge = 6 pt!).
    private let btnH: CGFloat = 38
    private let padEdge: CGFloat = 6
    private let gap: CGFloat = 5
    private var lastRenderedSeconds: Int?

    public override init(frame: CGRect) {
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

        // V101 (#8): Lighter Reset / +1 Min. button appearance.
        auxButton.contentLayout = .singleLabel
        auxButton.restingColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.24, alpha: 1)
                : UIColor(white: 0.96, alpha: 1)
        }
        auxButton.hoverSurfaceColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.30, alpha: 1)
                : UIColor(white: 0.92, alpha: 1)
        }
        auxButton.pressedSurfaceColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.34, alpha: 1)
                : UIColor(white: 0.88, alpha: 1)
        }
        auxButton.primaryLabel.font = AppTheme.futuraDemi(13.5)
        auxButton.primaryLabel.textColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.45, green: 0.72, blue: 1.0, alpha: 1)
                : UIColor(red: 0.20, green: 0.54, blue: 0.96, alpha: 1)
        }
        auxButton.addTarget(self, action: #selector(auxTapped), for: .touchUpInside)
        addSubview(auxButton)

        timeButton.contentLayout = .stackedRollingTime
        timeButton.restingColor = AppTheme.modeRest
        timeButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        timeButton.pressedSurfaceColor = AppTheme.pressed
        timeButton.secondaryLabel.font = AppTheme.futuraDemi(9.5)
        timeButton.secondaryLabel.textColor = AppTheme.muted
        timeButton.addTarget(self, action: #selector(timeTapped), for: .touchUpInside)
        addSubview(timeButton)

        closeButton.contentLayout = .iconOnly
        closeButton.customIconSide = 24
        closeButton.restingColor = .clear
        closeButton.hoverSurfaceColor = AppTheme.hover
        closeButton.pressedSurfaceColor = AppTheme.pressed
        closeButton.iconView.image = UIImage(named: "B01CloseGreen", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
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

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Computes dynamic width strictly adapting to the active state & formatted time readout.
    public func preferredWidth() -> CGFloat {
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
        // V101 (#8): Play/Pause and Close buttons are exact squares (`btnH × btnH`).
        let playW: CGFloat = isFinished ? 86 : btnH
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
        let textW = timeButton.rollingDigits.preferredWidth(for: timeStr)
        let timeW: CGFloat = max(76, textW + 20)
        let closeW: CGFloat = btnH // Exact square `38 × 38` matching Play/Pause!

        var total = padEdge * 2 + playW + gap + timeW + gap + closeW
        if showAux { total += auxW + gap }
        return LayoutMetrics(playW: playW, auxW: auxW, showAux: showAux,
                             timeW: timeW, closeW: closeW, totalWidth: total)
    }

    @objc public func syncFromEngine() {
        let engine = TimerEngine.shared
        let green = AppTheme.penSelection
        let greenHover = green.withAlphaComponent(0.88)
        let greenPressed = UIColor(red: 0.25, green: 0.50, blue: 0.30, alpha: 1)
        let lightSurface = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.24, alpha: 1)
                : UIColor(white: 0.955, alpha: 1)
        }
        let lightHover = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.30, alpha: 1)
                : UIColor(white: 0.91, alpha: 1)
        }
        let lightPressed = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.35, alpha: 1)
                : UIColor(white: 0.87, alpha: 1)
        }

        switch engine.state {
        case .idle, .paused:
            playPauseButton.contentLayout = .iconOnly
            playPauseButton.customIconSide = 27
            playPauseButton.restingColor = lightSurface
            playPauseButton.hoverSurfaceColor = lightHover
            playPauseButton.pressedSurfaceColor = lightPressed
            playPauseButton.iconView.image = UIImage(named: "B01PlayGreen", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
                .withRenderingMode(.alwaysOriginal)
            playPauseButton.isEnabled = engine.canStart
            playPauseButton.alpha = engine.canStart ? 1.0 : 0.45
            playPauseButton.accessibilityLabel = "Starten"

        case .running:
            playPauseButton.contentLayout = .iconOnly
            playPauseButton.customIconSide = 27
            playPauseButton.restingColor = lightSurface
            playPauseButton.hoverSurfaceColor = lightHover
            playPauseButton.pressedSurfaceColor = lightPressed
            playPauseButton.iconView.image = UIImage(named: "B01PauseGreen", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
                .withRenderingMode(.alwaysOriginal)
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
        let newSeconds = engine.currentSeconds
        let prevSeconds = lastRenderedSeconds
        lastRenderedSeconds = newSeconds
        let rollUp: Bool
        if let prev = prevSeconds, prev != newSeconds {
            rollUp = newSeconds > prev
        } else {
            rollUp = (engine.mode == .stopwatch)
        }
        timeButton.rollingDigits.setText(engine.formattedDisplayTime,
                                         rollUp: rollUp,
                                         animated: prevSeconds != nil && window != nil)

        // V101 (#8): Popover may ONLY open in initial/idle state (NOT paused, running, or finished!).
        let timeTappable = (engine.state == .idle)
        timeButton.isUserInteractionEnabled = timeTappable
        timeButton.isPencilHovered = timeTappable ? timeButton.isPencilHovered : false
        timeButton.accessibilityLabel = "\(engine.mode.title) \(engine.formattedDisplayTime)"

        setNeedsLayout()
        onSizeChanged?()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        let m = computeMetrics()
        let y = (bounds.height - btnH) * 0.5
        var x = padEdge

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
        let willStart = (TimerEngine.shared.state == .idle || TimerEngine.shared.state == .paused) && TimerEngine.shared.canStart
        TimerEngine.shared.togglePlayPause()
        if willStart {
            onPlayStarted?()
        }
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
        guard TimerEngine.shared.state == .idle else { return }
        onTimeButtonTapped?(timeButton, timeButton.wasPressedByPencil)
    }

    @objc private func closeTapped() {
        onActionFeedback?(closeButton, closeButton.wasPressedByPencil)
        onCloseTapped?(closeButton.wasPressedByPencil)
    }
}

// MARK: - Mode Selector Card With Blattwerk Green Icon

private final class ZeitmesserModeCardButton: AccessoryButton {
    let iconView = UIImageView()
    let titleTextLabel = UILabel()

    init(title: String, iconName: String) {
        super.init(frame: .zero)
        restingColor = AppTheme.modeRest
        selectedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.18)
        hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        pressedSurfaceColor = AppTheme.pressed
        animatePressScale = true
        layer.cornerRadius = 13
        layer.cornerCurve = .continuous

        iconView.image = UIImage(named: iconName, in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        titleTextLabel.text = title
        titleTextLabel.font = AppTheme.futuraDemi(14.5)
        titleTextLabel.textColor = AppTheme.ink
        titleTextLabel.textAlignment = .left
        titleTextLabel.isUserInteractionEnabled = false
        addSubview(titleTextLabel)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }
    required init?(coder: NSCoder) { fatalError("Use init(title:iconName:)") }

    func setActive(_ active: Bool) {
        isSelectedMode = active
        layer.borderWidth = active ? 1.6 : 0
        layer.borderColor = active ? AppTheme.penSelection.cgColor : UIColor.clear.cgColor
        titleTextLabel.textColor = active ? AppTheme.penSelection : AppTheme.ink
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconSide: CGFloat = 26
        let gap: CGFloat = 7
        let textW = ceil(titleTextLabel.sizeThatFits(CGSize(width: bounds.width, height: bounds.height)).width)
        let total = iconSide + gap + textW
        let startX = max(8, (bounds.width - total) * 0.5)
        iconView.frame = CGRect(x: startX, y: (bounds.height - iconSide) * 0.5,
                                width: iconSide, height: iconSide)
        titleTextLabel.frame = CGRect(x: startX + iconSide + gap, y: 0,
                                      width: min(bounds.width - startX - iconSide - gap - 6, textW + 2),
                                      height: bounds.height)
    }
}

// MARK: - Zeitmesser Popover ("Timer" | "Stoppuhr" + Live Duration Picker With Pencil Haptics)

public final class TimerSettingsPopoverViewController: UIViewController, BubbleHostedPanel, UIPickerViewDataSource, UIPickerViewDelegate {
    public var onBubbleDismiss: (() -> Void)?
    public var onBubbleSizeChange: (() -> Void)?
    public var onFeedback: ((UIView, Bool) -> Void)?

    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)

    private let timerModeButton = ZeitmesserModeCardButton(title: "Timer", iconName: "B01TimerGreen")
    private let stopwatchModeButton = ZeitmesserModeCardButton(title: "Stoppuhr", iconName: "B01StopwatchGreen")

    private let pickerContainer = UIView()
    private let hoursCaption = UILabel()
    private let minutesCaption = UILabel()
    private let secondsCaption = UILabel()
    private let picker = UIPickerView()

    // V105 (#11): Two custom PencilSwitch toggles at the bottom of the Zeitmesser popover.
    private let switchesDivider = UIView()
    private let pauseCloseLabel = UILabel()
    private let pauseCloseSwitch = PencilSwitch(frame: .zero)
    private let pauseDeactivateLabel = UILabel()
    private let pauseDeactivateSwitch = PencilSwitch(frame: .zero)

    // V101 (#8) / V105 (#11): Apple Pencil haptic feedback when stepping ALL THREE wheels (Std., Min., Sek.).
    private var wheelCanvasFeedbackStorage: UIFeedbackGenerator?
    private let wheelSelectionFeedback = UISelectionFeedbackGenerator()
    private var wheelPollLink: CADisplayLink?
    private var lastObservedWheelRows: [Int] = [-1, -1, -1]
    private var wheelScrollViews: [UIScrollView] = []

    @available(iOS 17.5, *)
    private var wheelCanvasFeedback: UICanvasFeedbackGenerator {
        if let cached = wheelCanvasFeedbackStorage as? UICanvasFeedbackGenerator { return cached }
        let gen = UICanvasFeedbackGenerator(view: picker)
        wheelCanvasFeedbackStorage = gen
        return gen
    }

    public init() {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = computePreferredSize()
    }
    public required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        wheelPollLink?.invalidate()
        wheelPollLink = nil
    }

    private func computePreferredSize() -> CGSize {
        let isTimer = (TimerEngine.shared.mode == .timer)
        // V105 (#11): Room for the two custom pause switches cleanly at the bottom.
        return CGSize(width: 332, height: isTimer ? 414 : 232)
    }

    public override func viewDidLoad() {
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

        timerModeButton.addTarget(self, action: #selector(selectTimerMode), for: .touchUpInside)
        stopwatchModeButton.addTarget(self, action: #selector(selectStopwatchMode), for: .touchUpInside)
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

        switchesDivider.backgroundColor = AppTheme.border
        view.addSubview(switchesDivider)

        pauseCloseLabel.text = "Pausieren, wenn die App geschlossen wird"
        pauseCloseLabel.font = AppTheme.futuraDemi(13)
        pauseCloseLabel.textColor = AppTheme.ink
        pauseCloseLabel.numberOfLines = 2
        view.addSubview(pauseCloseLabel)

        pauseCloseSwitch.isOn = TimerEngine.shared.pauseOnAppClose
        pauseCloseSwitch.addTarget(self, action: #selector(pauseOnCloseChanged), for: .valueChanged)
        view.addSubview(pauseCloseSwitch)

        pauseDeactivateLabel.text = "Pausieren, wenn das Zeitmesser Tool deaktiviert wird"
        pauseDeactivateLabel.font = AppTheme.futuraDemi(13)
        pauseDeactivateLabel.textColor = AppTheme.ink
        pauseDeactivateLabel.numberOfLines = 2
        view.addSubview(pauseDeactivateLabel)

        pauseDeactivateSwitch.isOn = TimerEngine.shared.pauseOnToolDeactivate
        pauseDeactivateSwitch.addTarget(self, action: #selector(pauseOnDeactivateChanged), for: .valueChanged)
        view.addSubview(pauseDeactivateSwitch)

        syncWheelsFromEngine(animated: false)
        applyModeVisuals()
    }

    @objc private func pauseOnCloseChanged() {
        onFeedback?(pauseCloseSwitch, pauseCloseSwitch.wasPressedByPencil)
        TimerEngine.shared.pauseOnAppClose = pauseCloseSwitch.isOn
    }

    @objc private func pauseOnDeactivateChanged() {
        onFeedback?(pauseDeactivateSwitch, pauseDeactivateSwitch.wasPressedByPencil)
        TimerEngine.shared.pauseOnToolDeactivate = pauseDeactivateSwitch.isOn
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startWheelHapticMonitor()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopWheelHapticMonitor()
    }

    private func startWheelHapticMonitor() {
        stopWheelHapticMonitor()
        wheelScrollViews = collectScrollViews(in: picker)
        lastObservedWheelRows = [
            picker.selectedRow(inComponent: 0),
            picker.selectedRow(inComponent: 1),
            picker.selectedRow(inComponent: 2)
        ]
        if #available(iOS 17.5, *) { wheelCanvasFeedback.prepare() }
        wheelSelectionFeedback.prepare()
        let link = CADisplayLink(target: self, selector: #selector(pollPickerWheelsForHaptics))
        link.add(to: .main, forMode: .common)
        wheelPollLink = link
    }

    private func stopWheelHapticMonitor() {
        wheelPollLink?.invalidate()
        wheelPollLink = nil
        wheelScrollViews.removeAll()
    }

    private func collectScrollViews(in root: UIView) -> [UIScrollView] {
        var result: [UIScrollView] = []
        for sub in root.subviews {
            if let sv = sub as? UIScrollView {
                result.append(sv)
            }
            // Always recurse because UIPickerColumnView wraps nested table/scroll views!
            result.append(contentsOf: collectScrollViews(in: sub))
        }
        return result
    }

    @objc private func pollPickerWheelsForHaptics() {
        guard !pickerContainer.isHidden, picker.window != nil, picker.bounds.width > 1 else { return }
        if wheelScrollViews.isEmpty {
            wheelScrollViews = collectScrollViews(in: picker)
        }
        // V105 (#11): UIPickerView uses multiple nested UIScrollViews/UITableViews PER column!
        // Assign every discovered scroll view to its real column index (0 = Std., 1 = Min., 2 = Sek.)
        // using its horizontal center inside `picker`, so ALL 3 wheels emit crisp haptics!
        let colW = picker.bounds.width / 3.0
        let rowH: CGFloat = 34
        var emittedForCol: [Bool] = [false, false, false]
        for sv in wheelScrollViews where sv.window != nil && sv.bounds.height > 20 {
            guard sv.isTracking || sv.isDragging || sv.isDecelerating else { continue }
            let midX = sv.convert(CGPoint(x: sv.bounds.midX, y: sv.bounds.midY), to: picker).x
            let comp = max(0, min(2, Int(floor(midX / max(1, colW)))))
            if emittedForCol[comp] { continue }
            let approxRow = Int(((sv.contentOffset.y + sv.adjustedContentInset.top) / rowH).rounded())
            if approxRow != lastObservedWheelRows[comp] {
                lastObservedWheelRows[comp] = approxRow
                emittedForCol[comp] = true
                emitWheelStepHaptic(forComponent: comp)
            }
        }
    }

    private func emitWheelStepHaptic(forComponent component: Int) {
        let colW = max(1, picker.bounds.width / 3)
        let center = CGPoint(x: (CGFloat(component) + 0.5) * colW, y: picker.bounds.midY)
        if #available(iOS 17.5, *) {
            wheelCanvasFeedback.alignmentOccurred(at: center)
            wheelCanvasFeedback.prepare()
        }
        wheelSelectionFeedback.selectionChanged()
        wheelSelectionFeedback.prepare()
    }

    private func syncWheelsFromEngine(animated: Bool) {
        let total = TimerEngine.shared.configuredSeconds
        let h = min(99, total / 3600)
        let m = (total % 3600) / 60
        let s = total % 60
        picker.selectRow(h, inComponent: 0, animated: animated)
        picker.selectRow(m, inComponent: 1, animated: animated)
        picker.selectRow(s, inComponent: 2, animated: animated)
        lastObservedWheelRows = [h, m, s]
    }

    private func applyModeVisuals() {
        let isTimer = (TimerEngine.shared.mode == .timer)
        timerModeButton.setActive(isTimer)
        stopwatchModeButton.setActive(!isTimer)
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

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        heading.frame = CGRect(x: 60, y: 15, width: max(80, w - 120), height: 32)
        close.frame = CGRect(x: w - 54, y: 10, width: 42, height: 42)

        let pad: CGFloat = 16
        let gap: CGFloat = 8
        let tabW = (w - pad * 2 - gap) * 0.5
        timerModeButton.setRestingFrame(CGRect(x: pad, y: 60, width: tabW, height: 44))
        stopwatchModeButton.setRestingFrame(CGRect(x: pad + tabW + gap, y: 60, width: tabW, height: 44))

        var yCursor: CGFloat = 114
        if !pickerContainer.isHidden {
            let pickerH: CGFloat = 178
            pickerContainer.frame = CGRect(x: pad, y: yCursor, width: w - pad * 2, height: pickerH)
            let colW = pickerContainer.bounds.width / 3
            hoursCaption.frame = CGRect(x: 0, y: 0, width: colW, height: 18)
            minutesCaption.frame = CGRect(x: colW, y: 0, width: colW, height: 18)
            secondsCaption.frame = CGRect(x: colW * 2, y: 0, width: colW, height: 18)
            picker.frame = CGRect(x: 0, y: 18, width: pickerContainer.bounds.width,
                                  height: max(120, pickerH - 18))
            yCursor += pickerH + 4
        } else {
            yCursor = 112
        }

        switchesDivider.frame = CGRect(x: pad, y: yCursor, width: w - pad * 2, height: 1)
        yCursor += 10
        let switchW: CGFloat = 58
        let switchH: CGFloat = 34
        let labelW = max(100, w - pad * 2 - switchW - 12)
        let rowH: CGFloat = 46

        pauseCloseLabel.frame = CGRect(x: pad, y: yCursor, width: labelW, height: rowH)
        pauseCloseSwitch.frame = CGRect(x: w - pad - switchW,
                                        y: yCursor + (rowH - switchH) * 0.5,
                                        width: switchW, height: switchH)
        yCursor += rowH + 4

        pauseDeactivateLabel.frame = CGRect(x: pad, y: yCursor, width: labelW, height: rowH)
        pauseDeactivateSwitch.frame = CGRect(x: w - pad - switchW,
                                             y: yCursor + (rowH - switchH) * 0.5,
                                             width: switchW, height: switchH)
    }

    // MARK: UIPickerViewDataSource & UIPickerViewDelegate

    public func numberOfComponents(in pickerView: UIPickerView) -> Int { 3 }

    public func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
        component == 0 ? 100 : 60
    }

    public func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat {
        max(60, (pickerView.bounds.width - 12) / 3)
    }

    public func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat { 34 }

    public func pickerView(_ pickerView: UIPickerView,
                    viewForRow row: Int,
                    forComponent component: Int,
                    reusing view: UIView?) -> UIView {
        let lbl = (view as? UILabel) ?? UILabel()
        lbl.textAlignment = .center
        // V101 (#8): Use app font (`AppTheme.futuraDemi`) for picker digits!
        lbl.font = AppTheme.futuraDemi(20)
        lbl.textColor = AppTheme.ink
        lbl.text = String(format: "%02d", row)
        return lbl
    }

    public func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
        if lastObservedWheelRows.indices.contains(component) && lastObservedWheelRows[component] != row {
            lastObservedWheelRows[component] = row
            emitWheelStepHaptic(forComponent: component)
        }
        let h = pickerView.selectedRow(inComponent: 0)
        let m = pickerView.selectedRow(inComponent: 1)
        let s = pickerView.selectedRow(inComponent: 2)
        TimerEngine.shared.setConfiguredTimer(hours: h, minutes: m, seconds: s)
    }
}
