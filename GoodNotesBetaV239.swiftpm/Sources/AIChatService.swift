import Foundation

// V224 (#7): KI-Chat-System — Groq (OpenAI-kompatibel) mit dem kompletten
// Rate-Limit-System: 4 Limits (Tokens/Anfragen × Minute/Tag), Multi-Key-Rotation
// (max 10 Keys, automatisch im Hintergrund), RAM-Cache der Reset-Zeiten
// („Min-Limit erschöpft → RAM-Cache + Reset-Zeit"), Tageslimit-Summe über alle
// Keys (pro Key das meist-verbrauchte Metrum) und Neustart-Neuer-Tag-Check.
// Harte Regeln aus dem Auftrag:
//  * V229 (#4): Chatverläufe werden auf Nutzer-Wunsch PERSISTIERT
//    (`AIChatStore`, eine JSON-Datei) — mit Titel, Umbenennen/Löschen in der
//    Chat-Seitenleiste und „Alle Chatverläufe löschen" in den Einstellungen.
//  * V226 (#7f): Bilder werden JETZT gesendet (Groq-Vision-Modell, base64).
//  * V226 (#7e): Antworten werden als Markdown GERICHERT.

/// Eine Chat-Nachricht im OpenAI-kompatiblen Format.
struct AIChatMessage: Codable {
    let role: String // "system" | "user" | "assistant"
    let content: String
    /// V226 (#7f): optionale Bildanhänge (JPEG-Daten) — werden als
    /// `image_url`-data-URLs an das Vision-Modell gesendet.
    var images: [Data] = []
}

/// V229 (#4): Ein gespeicherter Chatverlauf der Seitenleiste.
struct StoredAIChat: Codable {
    var id: UUID
    var title: String
    var messages: [AIChatMessage]
    var createdAt: Date
    var updatedAt: Date
}

/// V229 (#4): Persistenz aller Chatverläufe (Datei `goodnotes-ai-chats.json`
/// im Documents-Verzeichnis). Die Seitenleiste des KI-Chats liest/schreibt
/// hierüber; Löschen/Umbenennen/„Alle löschen" laufen ebenfalls hierüber.
final class AIChatStore {
    static let shared = AIChatStore()
    static let didChangeNotification =
        Notification.Name("de.mertastudios.goodnotes.aiChatsChanged")

    private(set) var chats: [StoredAIChat] = []
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("goodnotes-ai-chats.json")
    }

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([StoredAIChat].self, from: data) {
            chats = decoded.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    func chat(withID id: UUID) -> StoredAIChat? {
        loadIfNeeded()
        return chats.first { $0.id == id }
    }

    /// Legt einen neuen, leeren Chat an (Titel „Neuer Chat") und gibt ihn zurück.
    @discardableResult
    func createChat() -> StoredAIChat {
        loadIfNeeded()
        let now = Date()
        let chat = StoredAIChat(id: UUID(), title: "Neuer Chat", messages: [],
                                createdAt: now, updatedAt: now)
        chats.insert(chat, at: 0)
        save()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        return chat
    }

    /// Schreibt den aktuellen Nachrichtenstand (Titel wird aus der ersten
    /// Nutzer-Nachricht abgeleitet, solange er noch der Standard ist).
    func update(id: UUID, messages: [AIChatMessage]) {
        loadIfNeeded()
        guard let idx = chats.firstIndex(where: { $0.id == id }) else { return }
        chats[idx].messages = messages
        chats[idx].updatedAt = Date()
        if chats[idx].title == "Neuer Chat",
           let firstUser = messages.first(where: { $0.role == "user" }) {
            let trimmed = firstUser.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                chats[idx].title = String(trimmed.prefix(42))
            }
        }
        chats.sort { $0.updatedAt > $1.updatedAt }
        save()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func rename(id: UUID, title: String) {
        loadIfNeeded()
        guard let idx = chats.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        chats[idx].title = trimmed.isEmpty ? "Neuer Chat" : trimmed
        chats[idx].updatedAt = Date()
        chats.sort { $0.updatedAt > $1.updatedAt }
        save()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func delete(id: UUID) {
        loadIfNeeded()
        chats.removeAll { $0.id == id }
        if chats.isEmpty {
            // Datei entfernen, damit kein leerer Stand zurückbleibt.
            if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        } else {
            save()
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func deleteAll() {
        loadIfNeeded()
        chats = []
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func save() {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(chats) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

/// Die vier Rate-Limits eines Keys (aus den Groq-Response-Headern).
struct AIKeyRateState {
    var limitTokensMinute: Double = 0
    var remainingTokensMinute: Double = 0
    var resetTokensMinute: Date = .distantPast
    var limitRequestsMinute: Double = 0
    var remainingRequestsMinute: Double = 0
    var resetRequestsMinute: Date = .distantPast
    var limitTokensDay: Double = 0
    var remainingTokensDay: Double = 0
    var limitRequestsDay: Double = 0
    var remainingRequestsDay: Double = 0
    var resetDay: Date = .distantPast

    /// Tageslimit erschöpft? (Rest = 0 bei bekanntem Limit)
    var isDayBlocked: Bool {
        (limitTokensDay > 0 && remainingTokensDay <= 0)
            || (limitRequestsDay > 0 && remainingRequestsDay <= 0)
    }

    /// Min-Limit erschöpft? → die Zeit, ab der wieder geschrieben werden darf.
    var minuteBlockedUntil: Date? {
        var until: Date? = nil
        if limitTokensMinute > 0, remainingTokensMinute <= 0 {
            until = max(until ?? .distantPast, resetTokensMinute)
        }
        if limitRequestsMinute > 0, remainingRequestsMinute <= 0 {
            until = max(until ?? .distantPast, resetRequestsMinute)
        }
        return until
    }

    /// Neuer-Tag-Check: Tageslimits sind nach dem Reset wieder voll.
    mutating func rollDayIfNeeded(now: Date = Date()) {
        if resetDay > .distantPast, now >= resetDay {
            remainingTokensDay = limitTokensDay
            remainingRequestsDay = limitRequestsDay
            resetDay = .distantPast
        }
    }

    /// Das MEIST-verbrauchte Metrum (Tokens/Tag vs. Anfragen/Tag) — dessen
    /// Rest-Anteil bestimmt den Key („pro Key meist-verbrauchtes Metrum").
    var dayRemainingFraction: Double {
        var frac = 1.0
        if limitTokensDay > 0 { frac = min(frac, remainingTokensDay / limitTokensDay) }
        if limitRequestsDay > 0 { frac = min(frac, remainingRequestsDay / limitRequestsDay) }
        return max(0, min(1, frac))
    }

    /// (Rest, Limit) des meist-verbrauchten Tages-Metrums — zum Summieren.
    var bindingDayTotals: (remaining: Double, limit: Double) {
        let tFrac = limitTokensDay > 0 ? remainingTokensDay / limitTokensDay : 1
        let rFrac = limitRequestsDay > 0 ? remainingRequestsDay / limitRequestsDay : 1
        if limitTokensDay > 0, tFrac <= rFrac {
            return (remainingTokensDay, limitTokensDay)
        }
        if limitRequestsDay > 0 {
            return (remainingRequestsDay, limitRequestsDay)
        }
        return (0, 0)
    }
}

/// V239 (#1): Rate-Stand ist persistierbar (Tageslimit überlebt den Neustart).
extension AIKeyRateState: Codable {}

final class AIChatService {

    static let shared = AIChatService()

    /// Groq-Standardmodell (OpenAI-kompatibler Chat-Completions-Endpunkt).
    // V225 (#6b): „Modell wechseln (günstig, gut für alle Schulfächer)" — Groq hat
    // `llama-3.3-70b-versatile` zum 2026-08-16 abgeschaltet (404 model_not_found).
    // Ersatz laut Groq: `openai/gpt-oss-120b` (131k Kontext, ~0,15 $/0,60 $ pro 1M
    // Tokens — günstig und stark in allen Fächern). Der günstigste `openai/gpt-oss-20b`
    // dient nur dem Mini-Probe-Request zum Auslesen der Limits.
    static let model = "openai/gpt-oss-120b"
    static let probeModel = "openai/gpt-oss-20b"
    /// V226 (#7f): „das Grok-Vision-Modell" — Groq-Vision-Modell für Anfragen MIT
    /// Bildanhängen. Stand 12/2026: llama-4-scout (07/2026) und qwen3.6-27b (09/2026)
    /// sind abgeschaltet; der empfohlene Multimodal-Nachfolger ist `qwen/qwen3.8-27b`
    /// (Bild + Text, 131k Kontext). gpt-oss-120b liest KEINE Bilder.
    static let visionModel = "qwen/qwen3.8-27b"

    /// V224 (#7e): Personality-Prompt KURZ — Schulassistent, einfach/kurz, bei
    /// Verständnisbedarf ausführlich, App = Fanmade-Projekt, Antworten in Markdown.
    static let personality =
        "Du bist ein Schulassistent. Antworte einfach und kurz. " +
        "Wenn ich etwas nicht verstehe, dann erkläre es mir ausführlicher. " +
        "Die App \"GoodNotes Advanced\" ist ein Fanmade Projekt. Antworte in Markdown."

    /// V229 (#4): FESTER, unveränderbarer System-Prompt — wird in den
    /// Einstellungen nur angezeigt (klein, neben der Personalität) und immer
    /// als erste System-Nachricht gesendet.
    static let systemPrompt = "Antworte in Markdown."

    /// V227 (#7): In den Einstellungen gepflegte Persönlichkeit (Fallback:
    /// Standard oben, falls das Feld leer ist).
    static var effectivePersonality: String {
        let custom = AIProviderKeyStore.personality
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? personality : custom
    }

    /// „Synchronisiert/Nicht synchronisiert" (7d) + Zustands-Updates für die UI.
    static let didChangeNotification = Notification.Name("de.mertastudios.goodnotes.aiChatStateChanged")

    /// V224 (#7d): Sync-Status — startet „nicht synchronisiert"; jeder gesendeten
    /// Nachricht setzt auf „synchronisiert"; Anbieter-/Key-Änderungen zurück.
    private(set) var isSynced = false

    /// Key-Name → Limits. V239 (#1): PERSISTIERT (UserDefaults JSON) — beim
    /// erneuten Öffnen der App steht der Tagesstand wieder da (nach Ablauf
    /// der Reset-Zeit automatisch wieder voll), statt leer zu starten.
    private var keyStates: [String: AIKeyRateState] = [:]
    private static let rateStateStoreKey = "goodnotes.aiRateStates.v1"
    private var activeKeyIndex = 0
    private var didInitialSync = false
    private var lastErrorContext: String?
    private let workQueue = DispatchQueue(label: "de.mertastudios.goodnotes.aiChatService")

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(providerConfigChanged),
            name: AIProviderKeyStore.didChangeNotification, object: nil)
        loadPersistedRateStates()
    }

    /// V239 (#1): Persistierte Tagesstände laden + Neuer-Tag-Check anwenden —
    /// die App zeigt nach dem Neustart exakt den Stand von vor dem Schließen
    /// (voll, wenn die Reset-Zeit inzwischen abgelaufen ist).
    private func loadPersistedRateStates() {
        guard let data = UserDefaults.standard.data(forKey: Self.rateStateStoreKey),
              let decoded = try? JSONDecoder().decode([String: AIKeyRateState].self, from: data),
              !decoded.isEmpty else { return }
        let now = Date()
        let validNames = Set(AIProviderKeyStore.keyNames())
        var restored: [String: AIKeyRateState] = [:]
        for (name, var state) in decoded where validNames.contains(name) {
            state.rollDayIfNeeded(now: now)
            restored[name] = state
        }
        guard !restored.isEmpty else { return }
        keyStates = restored
        if hasDayLimitData { isSynced = true }
    }

    /// V239 (#1): Aktuellen Stand speichern (wird bei jedem Header-Update
    /// und jeder Key-Migration aufgerufen).
    private func persistRateStates() {
        guard let data = try? JSONEncoder().encode(keyStates) else { return }
        UserDefaults.standard.set(data, forKey: Self.rateStateStoreKey)
    }

    @objc private func providerConfigChanged() {
        // V224 (#7d) / V239 (#1): Keys ändern heißt NICHT mehr „alles vergessen“ —
        // behaltene Keys behalten ihre persistierten Tagesstände, ein
        // umbenannter Key migriert seinen Stand auf den neuen Namen
        // (genau ein verschwundener + ein neuer Name), gelöschte fallen heraus.
        let currentNames = Set(AIProviderKeyStore.keyNames())
        let oldNames = Set(keyStates.keys)
        var migrated = keyStates.filter { currentNames.contains($0.key) }
        let vanished = oldNames.subtracting(currentNames)
        let appeared = currentNames.subtracting(oldNames)
        if vanished.count == 1, appeared.count == 1,
           let oldName = vanished.first, let newName = appeared.first,
           let state = keyStates[oldName] {
            migrated[newName] = state
        }
        keyStates = migrated
        // Mit wiederhergestellten Tagesdaten darf der Balken sofort erscheinen.
        isSynced = hasDayLimitData
        didInitialSync = false
        persistRateStates()
        notifyChanged()
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    // MARK: - Zustand für die UI

    var hasProvider: Bool { AIProviderKeyStore.providerRaw == "groq" }
    var hasKeys: Bool { AIProviderKeyStore.keyCount() > 0 }

    /// V227 (#8): Zustand über ALLE Keys — nicht nur über den aktiven. Die UI ist
    /// nur dann gesperrt, wenn KEIN Key mehr nutzbar ist (Rotation greift sonst).
    private func rolledState(for name: String) -> AIKeyRateState {
        var state = keyStates[name] ?? AIKeyRateState()
        state.rollDayIfNeeded()
        return state
    }

    private var hasUsableKey: Bool {
        let now = Date()
        return AIProviderKeyStore.keyNames().contains { name in
            let state = rolledState(for: name)
            if let blocked = state.minuteBlockedUntil, blocked > now { return false }
            if state.isDayBlocked { return false }
            return true
        }
    }

    /// Min-Limit: früheste Reset-Zeit, ab der wieder geschrieben werden kann —
    /// gilt nur, wenn kein Key nutzbar ist und die Sperre nicht vom Tageslimit kommt.
    var minuteBlockedUntil: Date? {
        guard !hasUsableKey else { return nil }
        let now = Date()
        var earliest: Date?
        for name in AIProviderKeyStore.keyNames() {
            let state = rolledState(for: name)
            guard !state.isDayBlocked,
                  let blocked = state.minuteBlockedUntil, blocked > now else { continue }
            earliest = min(earliest ?? blocked, blocked)
        }
        return earliest
    }

    /// Tageslimit erschöpft: früheste Tages-Reset-Zeit (gilt nur, wenn kein Key
    /// mehr nutzbar ist). Die UI zeigt dann Stunden+Minuten statt eines Countdowns.
    var dayBlockedUntil: Date? {
        guard !hasUsableKey else { return nil }
        let now = Date()
        var earliest: Date?
        for name in AIProviderKeyStore.keyNames() {
            let state = rolledState(for: name)
            guard state.isDayBlocked, state.resetDay > now else { continue }
            earliest = min(earliest ?? state.resetDay, state.resetDay)
        }
        return earliest
    }

    /// Ob überhaupt Tages-Limitdaten vorliegen (sonst wäre „100 %" nur geraten).
    var hasDayLimitData: Bool {
        keyStates.values.contains { $0.limitTokensDay > 0 || $0.limitRequestsDay > 0 }
    }

    /// Tageslimit über ALLE Keys: pro Key das meist-verbrauchte Metrum, summiert.
    /// 1.0 = alles übrig, 0.0 = erschöpft. („Tageslimit-Balken grün/grau".)
    var dayRemainingFraction: Double {
        var remaining = 0.0
        var limit = 0.0
        for (_, st) in keyStates {
            var st = st
            st.rollDayIfNeeded()
            let totals = st.bindingDayTotals
            remaining += totals.remaining
            limit += totals.limit
        }
        guard limit > 0 else { return 1 }
        return max(0, min(1, remaining / limit))
    }

    /// „Nutzungslimits: X % übrig" (Prozente, gerundet).
    var dayRemainingPercent: Int {
        Int((dayRemainingFraction * 100).rounded())
    }

    // MARK: - Senden

    enum SendOutcome {
        case success(String)
        case failure(String)
    }

    /// Sendet eine Nachricht MIT vollem Kontext (alle vorigen Nachrichten+Antworten)
    /// und dem Fehler-Kontext des letzten Fehlers („beim nächsten Senden mitgegeben").
    func send(history: [AIChatMessage], completion: @escaping (SendOutcome) -> Void) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let names = AIProviderKeyStore.keyNames()
            guard !names.isEmpty else {
                DispatchQueue.main.async { completion(.failure("Kein API-Key hinterlegt.")) }
                return
            }
            // Erster Sync: ALLE Keys abfragen („beim ersten Synchronisieren werden
            // alle Keys abgefragt, danach nur noch der benutzte Key").
            if !self.didInitialSync {
                self.didInitialSync = true
                for name in names {
                    _ = self.performProbeRequest(keyName: name)
                }
            }
            // Rotation: erschöpfte Keys wechseln; alle erschöpft → nicht senden.
            guard let pair = self.nextUsableKey(now: Date()) else {
                DispatchQueue.main.async { completion(.failure("Alle Keys sind aktuell erschöpft.")) }
                return
            }
            let keyName = pair.name
            let keyValue = pair.value
            // V229 (#4): FESTER System-Prompt zuerst, dann die Personalität.
            var messages: [AIChatMessage] = [AIChatMessage(role: "system", content: Self.systemPrompt),
                                             AIChatMessage(role: "system", content: Self.effectivePersonality)]
            messages.append(contentsOf: history)
            if let err = self.lastErrorContext {
                messages.append(AIChatMessage(
                    role: "system",
                    content: "Hinweis: Der vorherige Aufruf schlug fehl: \(err)"))
            }
            // V226 (#7f): enthält der Verlauf Bilder → Vision-Modell, sonst Text-Modell.
            let useVision = history.contains { !$0.images.isEmpty }
            // V226 (#7k): „die maximalen Zeichen pro Nachricht … was Realistisches" —
            // 4096 Output-Tokens statt 2048 (Antworten laufen nicht mehr mittendrin ab).
            self.performChatRequest(keyName: keyName, keyValue: keyValue,
                                    model: useVision ? Self.visionModel : Self.model,
                                    messages: messages, maxTokens: 4096) { outcome in
                DispatchQueue.main.async {
                    switch outcome {
                    case .success(let response):
                        self.lastErrorContext = nil
                        self.isSynced = true
                        self.notifyChanged()
                        completion(.success(response.text))
                    case .failure(let error):
                        self.lastErrorContext = error
                        completion(.failure(error))
                    }
                }
            }
        }
    }

    // MARK: - Requests

    private struct ChatResponse {
        var text: String
    }

    /// Eigener Outcome-Typ (Swifts `Result` verlangt `Error`-konformen Failure).
    private enum ChatRequestOutcome {
        case success(ChatResponse)
        case failure(String)
    }

    /// Minimaler Request zum Auslesen der Limits eines Keys (erster Sync).
    private func performProbeRequest(keyName: String) {
        guard let keyValue = AIProviderKeyStore.keyValue(named: keyName) else { return }
        let semaphore = DispatchSemaphore(value: 0)
        performChatRequest(keyName: keyName, keyValue: keyValue, model: Self.probeModel,
                           messages: [AIChatMessage(role: "user", content: "hi")],
                           maxTokens: 1) { _ in semaphore.signal() }
        _ = semaphore.wait(timeout: .now() + 20)
    }

    private func performChatRequest(keyName: String, keyValue: String, model: String,
                                    messages: [AIChatMessage], maxTokens: Int,
                                    completion: @escaping (ChatRequestOutcome) -> Void) {
        guard let url = URL(string: "https://api.groq.com/openai/v1/chat/completions") else {
            completion(.failure("Ungültige API-Adresse."))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(keyValue)", forHTTPHeaderField: "Authorization")
        // V226 (#7f): Messages MIT Bildern werden als Content-ARRAY gesendet
        // (OpenAI-kompatibel): text-Teil + `image_url` mit JPEG-data-URL.
        let msgPayload: [[String: Any]] = messages.map { m in
            if m.images.isEmpty {
                return ["role": m.role, "content": m.content]
            }
            var parts: [[String: Any]] = [["type": "text", "text": m.content]]
            for data in m.images {
                parts.append([
                    "type": "image_url",
                    "image_url": ["url": "data:image/jpeg;base64," + data.base64EncodedString()]
                ])
            }
            return ["role": m.role, "content": parts]
        }
        var payload: [String: Any] = [
            "model": model,
            "messages": msgPayload,
            "temperature": 0.6,
            "max_tokens": maxTokens,
        ]
        // V225 (#6b): gpt-oss ist ein Reasoning-Modell — „low" hält die
        // Denk-Phase kurz, damit sie nicht gegen max_tokens läuft.
        // (Nur für gpt-oss — andere Modelle kennen das Feld nicht.)
        if model.hasPrefix("openai/gpt-oss") {
            payload["reasoning_effort"] = "low"
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            // V225 (#6b): CRASH nach Senden/Warten — die URLSession-Completion läuft auf
            // einer BG-Queue; `updateRateState`/`markKeyExhausted` rufen `notifyChanged()`
            // (NotificationCenter) und deren UIKit-Beobachter liefen damit vom BG = Crash.
            // ALLES (State-Mutation + Notifications + Completion) auf den Main-Thread holen.
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    completion(.failure(error.localizedDescription))
                    return
                }
                let http = response as? HTTPURLResponse
                if let headers = http?.allHeaderFields {
                    self.updateRateState(keyName: keyName, headers: headers)
                }
                guard let http else {
                    completion(.failure("Keine Antwort vom Server."))
                    return
                }
                if http.statusCode == 429 {
                    self.markKeyExhausted(keyName: keyName, headers: http.allHeaderFields)
                    completion(.failure("Nutzungslimit erreicht."))
                    return
                }
                guard (200..<300).contains(http.statusCode), let data else {
                    // V225 (#6b): Roh-JSON (Screenshot: model_not_found) → saubere,
                    // lesbare Fehlermeldung ohne JSON-Rohschnittstelle.
                    var detail: String?
                    if let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let err = obj["error"] as? [String: Any] {
                        detail = err["message"] as? String
                    }
                    if detail == nil, let data, let body = String(data: data, encoding: .utf8),
                       !body.isEmpty {
                        detail = String(body.prefix(120))
                    }
                    completion(.failure("Server-Fehler (\(http.statusCode)). \(detail ?? "")"))
                    return
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = obj["choices"] as? [[String: Any]],
                      let first = choices.first,
                      let message = first["message"] as? [String: Any],
                      let text = message["content"] as? String else {
                    completion(.failure("Ungültige Antwort der KI."))
                    return
                }
                completion(.success(ChatResponse(text: text)))
            }
        }
        task.resume()
    }

    // MARK: - Rotation

    /// Nächster nutzbarer Key (Hintergrund-Rotation): erschöpfte Keys werden
    /// übersprungen; sind alle erschöpft, liefert nil (→ Countdown in der UI).
    private func nextUsableKey(now: Date) -> (name: String, value: String)? {
        let names = AIProviderKeyStore.keyNames()
        guard !names.isEmpty else { return nil }
        for step in 0..<names.count {
            let idx = (activeKeyIndex + step) % names.count
            let name = names[idx]
            var state = keyStates[name] ?? AIKeyRateState()
            state.rollDayIfNeeded(now: now)
            keyStates[name] = state
            if let blocked = state.minuteBlockedUntil, blocked > now { continue }
            // V227 (#8): tages-erschöpfte Keys werden ebenfalls übersprungen
            // (vorher zählten sie als „nutzbar" und der Balken blieb bei 100 %).
            if state.isDayBlocked { continue }
            guard let value = AIProviderKeyStore.keyValue(named: name) else { continue }
            activeKeyIndex = idx
            return (name, value)
        }
        return nil
    }

    // MARK: - Header-Auswertung

    private func markKeyExhausted(keyName: String, headers: [AnyHashable: Any]) {
        var state = keyStates[keyName] ?? AIKeyRateState()
        let now = Date()
        // V227 (#8): 429 kann Minuten- ODER Tageslimit sein. Kurze Resets (<= 5 Min)
        // sperren nur die Minute; lange Resets (Stunden) sind das Tageslimit.
        let resetCandidates = [
            Self.date(fromResetHeader: headers, keys: ["x-ratelimit-reset-tokens-minute", "x-ratelimit-reset-tokens"]),
            Self.date(fromResetHeader: headers, keys: ["x-ratelimit-reset-requests-minute", "x-ratelimit-reset-requests"]),
            Self.date(fromResetHeader: headers, keys: ["x-ratelimit-reset-tokens-day"]),
            Self.date(fromResetHeader: headers, keys: ["x-ratelimit-reset-requests-day"])
        ].compactMap { $0 }
        let longestReset = resetCandidates.map { $0.timeIntervalSince(now) }.max() ?? 60
        if longestReset > 300 {
            if state.limitTokensDay <= 0 { state.limitTokensDay = 1 }
            if state.limitRequestsDay <= 0 { state.limitRequestsDay = 1 }
            state.remainingTokensDay = 0
            state.remainingRequestsDay = 0
            state.resetDay = now.addingTimeInterval(longestReset)
        } else {
            state.remainingTokensMinute = 0
            state.remainingRequestsMinute = 0
            if state.resetTokensMinute <= now {
                state.resetTokensMinute = Self.date(
                    fromResetHeader: headers,
                    keys: ["x-ratelimit-reset-tokens-minute", "x-ratelimit-reset-tokens"])
                    ?? now.addingTimeInterval(60)
            }
            if state.resetRequestsMinute <= now {
                state.resetRequestsMinute = Self.date(
                    fromResetHeader: headers,
                    keys: ["x-ratelimit-reset-requests-minute", "x-ratelimit-reset-requests"])
                    ?? now.addingTimeInterval(60)
            }
        }
        keyStates[keyName] = state
        notifyChanged()
    }

    private func updateRateState(keyName: String, headers: [AnyHashable: Any]) {
        var state = keyStates[keyName] ?? AIKeyRateState()
        let now = Date()
        // V227 (#8): Groq liefert die Header oft OHNE „-minute"-Suffix
        // (`x-ratelimit-limit-tokens` statt `…-tokens-minute`). Vorher wurden
        // dadurch alle Minuten-Limits nie erkannt (Balken dauerhaft 100,0 %,
        // kein Countdown, kein Key-Wechsel). Fallback-Namen ergänzt; die
        // Tages-Header behalten ihr „-day"-Suffix (eindeutig).
        // V238 (#1): Groq-Semantik korrigiert — die UNSUFFIXED Requests-Header
        // (`x-ratelimit-limit-requests`/`-remaining-`/`-reset-requests`) sind das
        // TAGESlimit (Requests Per Day), NICHT ein Minutenlimit; die unsuffixed
        // Tokens-Header sind TPM (Minute). Es gibt KEINE `*-day`-Header für
        // Requests (und keinen TPD-Header für Tokens). Vorher las der Code die
        // Tageslimits nur aus nicht existierenden `*-day`-Headern → Tagesdaten
        // blieben 0 → Balken/Badge zeigten ewig 100,0 % (auch bei leerem Limit).
        if let v = Self.double(headers, keys: ["x-ratelimit-limit-tokens-minute", "x-ratelimit-limit-tokens"]) {
            state.limitTokensMinute = v
        }
        if let v = Self.double(headers, keys: ["x-ratelimit-remaining-tokens-minute", "x-ratelimit-remaining-tokens"]) {
            state.remainingTokensMinute = v
        }
        if let d = Self.date(fromResetHeader: headers,
                             keys: ["x-ratelimit-reset-tokens-minute", "x-ratelimit-reset-tokens"]) {
            state.resetTokensMinute = max(state.resetTokensMinute, d)
        }
        // V238 (#1): Minuten-Requests NUR aus expliziten `-minute`-Headern —
        // die unsuffixed Requests-Header sind Tageswerte (s. unten).
        if let v = Self.double(headers, keys: ["x-ratelimit-limit-requests-minute"]) {
            state.limitRequestsMinute = v
        }
        if let v = Self.double(headers, keys: ["x-ratelimit-remaining-requests-minute"]) {
            state.remainingRequestsMinute = v
        }
        if let d = Self.date(fromResetHeader: headers,
                             keys: ["x-ratelimit-reset-requests-minute"]) {
            state.resetRequestsMinute = max(state.resetRequestsMinute, d)
        }
        if let v = Self.double(headers, keys: ["x-ratelimit-limit-tokens-day"]) {
            state.limitTokensDay = v
        }
        if let v = Self.double(headers, keys: ["x-ratelimit-remaining-tokens-day"]) {
            state.remainingTokensDay = v
        }
        // V238 (#1): Tages-Requests — explizit `-day` zuerst, sonst die
        // unsuffixed Groq-Header (RPD). Tages-Reset aus dem Requests-Reset
        // (fällt auf einen eventuellen Tokens-Day-Reset zurück).
        if let v = Self.double(headers, keys: ["x-ratelimit-limit-requests-day", "x-ratelimit-limit-requests"]) {
            state.limitRequestsDay = v
        }
        if let v = Self.double(headers, keys: ["x-ratelimit-remaining-requests-day", "x-ratelimit-remaining-requests"]) {
            state.remainingRequestsDay = v
        }
        if let d = Self.date(fromResetHeader: headers,
                             keys: ["x-ratelimit-reset-requests-day", "x-ratelimit-reset-requests", "x-ratelimit-reset-tokens-day"]) {
            state.resetDay = max(state.resetDay, d)
        }
        state.rollDayIfNeeded(now: now)
        keyStates[keyName] = state
        persistRateStates() // V239 (#1): Tagesstand sofort festhalten.
        notifyChanged()
    }

    private static func double(_ headers: [AnyHashable: Any], keys: [String]) -> Double? {
        for key in keys {
            for (k, v) in headers {
                if let ks = k as? String, ks.lowercased() == key {
                    if let d = v as? Double { return d }
                    if let s = v as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)) {
                        return d
                    }
                }
            }
        }
        return nil
    }

    /// Reset-Header sind Dauern wie „5m30s“ oder „21h59m59s“.
    private static func date(fromResetHeader headers: [AnyHashable: Any], keys: [String]) -> Date? {
        for key in keys {
            for (k, v) in headers {
                guard let ks = k as? String, ks.lowercased() == key, let s = v as? String else { continue }
                if let secs = durationSeconds(s) {
                    return Date().addingTimeInterval(secs)
                }
                if let d = Double(s.trimmingCharacters(in: .whitespaces)) {
                    // Epoch-Sekunden-Fallback.
                    if d > 1_000_000_000 { return Date(timeIntervalSince1970: d) }
                    return Date().addingTimeInterval(d)
                }
            }
        }
        return nil
    }

    /// „21h59m59s“ / „5m30s“ / „45s“ → Sekunden.
    private static func durationSeconds(_ raw: String) -> TimeInterval? {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !s.isEmpty else { return nil }
        var total: TimeInterval = 0
        var number = ""
        var sawUnit = false
        for ch in s {
            if ch.isNumber {
                number.append(ch)
            } else if let n = Double(number), ch == "h" || ch == "m" || ch == "s" {
                switch ch {
                case "h": total += n * 3600
                case "m": total += n * 60
                default: total += n
                }
                number = ""
                sawUnit = true
            } else {
                return nil
            }
        }
        if !number.isEmpty, let n = Double(number) { total += n; sawUnit = true }
        return sawUnit ? total : nil
    }
}
