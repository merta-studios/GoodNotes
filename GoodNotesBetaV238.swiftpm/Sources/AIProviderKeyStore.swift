import Foundation
import Security

// V223 (#8f): „Einstellungen → Besondere Funktionen → KI-Anbieter" — Anbieter-Auswahl
// („Groq" oder „Keiner", Default = „Keiner" = System deaktiviert) plus verschlüsselte
// API-Key-Ablage im iOS-Keychain (mehrere Accounts/Keys). Harte Regeln:
//  * Keys werden NIE wieder angezeigt (die UI sieht nur Zähler/Labels).
//  * Alle Keys können auf einmal gelöscht/zurückgesetzt werden.
//  * Chatverläufe werden NICHT gespeichert — es gibt hier bewusst keine Persistenz
//    für Gespräche; dieses Modul speichert ausschließlich Anbieter + API-Keys.
enum AIProviderKeyStore {

    /// UserDefaults-Flag: „none" (Default, System deaktiviert) oder „groq".
    static let providerDefaultsKey = "aiProviderRaw"
    /// V227 (#7): Persistierte Persönlichkeit des KI-Assistenten (große Textbox
    /// in den Einstellungen). Fehlt der Eintrag, gilt die Standard-Persönlichkeit
    /// (`AIChatService.personality`).
    static let personalityDefaultsKey = "aiPersonalityText"

    static var personality: String {
        get {
            if let stored = UserDefaults.standard.string(forKey: personalityDefaultsKey) {
                return stored
            }
            return AIChatService.personality
        }
        set {
            // Bewusst KEINE `didChangeNotification`: Tippen in der Textbox soll
            // weder Sync-Status noch Rate-Limit-Cache zurücksetzen. Der Chat
            // liest den Wert bei jedem Senden frisch.
            UserDefaults.standard.set(newValue, forKey: personalityDefaultsKey)
        }
    }

    /// V227 (#7): „Zurücksetzen" unter der Persönlichkeits-Textbox.
    static func resetPersonality() {
        personality = AIChatService.personality
    }
    /// V224 (#7): Anbieter-/Key-Änderungen melden (Sync-Status des Chats + Limits).
    static let didChangeNotification = Notification.Name("de.mertastudios.goodnotes.aiKeysDidChange")
    private static let service = "de.mertastudios.goodnotes.aikeys"

    static var providerRaw: String {
        get { UserDefaults.standard.string(forKey: providerDefaultsKey) ?? "none" }
        set {
            UserDefaults.standard.set(newValue, forKey: providerDefaultsKey)
            UserDefaults.standard.synchronize()
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    /// V224 (#7): Klartext-Zugriff AUSSCHLIESSLICH für den KI-Chat-Service
    /// (`AIChatService`). Der Key verlässt die App nie (nur `Authorization`-Header
    /// der API-Anfrage), wird nie angezeigt und nie protokolliert.
    static func keyValue(named name: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return nil }
        for item in items {
            let effective = (item[kSecAttrLabel as String] as? String) ?? "Key"
            guard effective == name, let account = item[kSecAttrAccount as String] as? String else { continue }
            let valQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
            ]
            var valResult: AnyObject?
            let valStatus = SecItemCopyMatching(valQuery as CFDictionary, &valResult)
            guard valStatus == errSecSuccess, let data = valResult as? Data,
                  let value = String(data: data, encoding: .utf8) else { continue }
            return value
        }
        return nil
    }

    /// Speichert einen API-Key verschlüsselt im Keychain. Der Klartext verlässt
    /// diesen Aufruf nie wieder und wird weder protokolliert noch zurückgegeben.
    /// V224 (#6): „das Key Formular soll auch den Namen enthalten" — jeder Key hat
    /// einen Pflicht-Namen (im Keychain als Label gespeichert, der Klartext des Keys
    /// selbst NIE).
    static func addKey(_ key: String, name: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !cleanName.isEmpty else { return }
        let account = UUID().uuidString
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: cleanName,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(trimmed.utf8),
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// V225 (#6a): Erstelldatum je Key (aus den Keychain-Attributen) — nur Metadaten,
    /// niemals die Inhalte.
    static func keyCreationDates() -> [String: Date] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return [:] }
        var out: [String: Date] = [:]
        for item in items {
            let name = (item[kSecAttrLabel as String] as? String) ?? "Key"
            if let created = item[kSecAttrCreationDate as String] as? Date {
                out[name] = created
            }
        }
        return out
    }

    /// NUR die Namen gespeicherter Keys (Älteste zuerst) — niemals die Inhalte.
    static func keyNames() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
        return items
            .sorted { lhs, rhs in
                let l = (lhs[kSecAttrCreationDate as String] as? Date) ?? .distantPast
                let r = (rhs[kSecAttrCreationDate as String] as? Date) ?? .distantPast
                return l < r
            }
            .map { ($0[kSecAttrLabel as String] as? String) ?? "Key" }
    }

    /// V224 (#6): „Klick auf den Namen → sofortige Lösch-Bestätigung" — löscht genau
    /// den einen Key mit diesem Namen.
    static func deleteKey(named name: String) {
        // Auch Alt-Keys OHNE Label löschbar (effektiver Name = Label ?? "Key").
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return }
        for item in items {
            let effective = (item[kSecAttrLabel as String] as? String) ?? "Key"
            guard effective == name, let account = item[kSecAttrAccount as String] as? String else { continue }
            let delQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(delQuery as CFDictionary)
        }
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// V238 (#13): Key umbenennen — nur das Keychain-Label ändern (der
    /// Klartext/Konto bleibt unberührt). Der neue Name muss eindeutig sein
    /// (Aufrufer prüft die Eindeutigkeit bereits; hier erneut abgesichert).
    static func renameKey(named name: String, to newName: String) {
        let cleanNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNew.isEmpty, cleanNew != name else { return }
        guard !keyNames().contains(cleanNew) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return }
        for item in items {
            let effective = (item[kSecAttrLabel as String] as? String) ?? "Key"
            guard effective == name, let account = item[kSecAttrAccount as String] as? String else { continue }
            let updQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemUpdate(updQuery as CFDictionary,
                          [kSecAttrLabel as String: cleanNew] as CFDictionary)
        }
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// NUR die Anzahl gespeicherter Keys — niemals die Inhalte.
    static func keyCount() -> Int {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return 0 }
        return items.count
    }

    /// Löscht alle gespeicherten Keys auf einmal.
    static func deleteAllKeys() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}
