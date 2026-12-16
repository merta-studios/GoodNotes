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
    private static let service = "de.mertastudios.goodnotes.aikeys"

    static var providerRaw: String {
        get { UserDefaults.standard.string(forKey: providerDefaultsKey) ?? "none" }
        set {
            UserDefaults.standard.set(newValue, forKey: providerDefaultsKey)
            UserDefaults.standard.synchronize()
        }
    }

    /// Speichert einen API-Key verschlüsselt im Keychain. Der Klartext verlässt
    /// diesen Aufruf nie wieder und wird weder protokolliert noch zurückgegeben.
    static func addKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let account = UUID().uuidString
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(trimmed.utf8),
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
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
    }
}
