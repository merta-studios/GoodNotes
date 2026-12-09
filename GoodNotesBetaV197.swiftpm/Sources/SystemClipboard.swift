import UIKit
import UniformTypeIdentifiers

/// V197 (#21): One clipboard for the WHOLE app — and it IS the system pasteboard.
///
/// The user's rule is explicit: the app must never keep a private clipboard. Copy a folder,
/// switch to another app, copy some text there, come back — the folder must still be pasteable,
/// and text copied elsewhere must be pasteable here. That only works if every copy goes through
/// `UIPasteboard.general` and every paste reads back from it.
///
/// Two kinds of payload are carried:
///  • the app's own objects (notebooks/folders/pages/ink) as a JSON blob under a private UTType;
///  • plain text and images under the standard system types, so other apps can consume them and
///    the app can consume theirs.
///
/// Because iOS wipes or invalidates pasteboard contents when the source app quits (and because a
/// cold start would otherwise lose the "Kopieren → app closed → Einfügen" flow), the last payload
/// this app itself produced is mirrored into `UserDefaults`. Reading prefers the live pasteboard
/// and only falls back to the mirror when the pasteboard no longer holds app content.
final class SystemClipboard {
    static let shared = SystemClipboard()

    /// Private UTType for app-internal objects (folders, notebooks, pages, ink strokes).
    static let appPayloadType = "de.mertastudios.goodnotes.clipboard-payload"

    enum ObjectKind: String, Codable {
        case folder
        case notebook
        case page
        case ink
    }

    struct Payload: Codable {
        var kind: ObjectKind
        /// Library identifiers (folders/notebooks) or page identifiers.
        var ids: [UUID]
        /// Document the pages belong to (`.page`/`.ink`).
        var documentID: UUID?
        /// Ink strokes for `.ink`, JSON-encoded.
        var strokesData: Data?
        /// Human readable label, used for the paste confirmation and menu titles.
        var label: String
        /// Creation time, for a stable ordering in the "Zwischenablage" area.
        var createdAt: Date
        /// Physical page width (mm) the ink was copied from, so paste keeps the physical size.
        var sourceWidthMM: Double?
    }

    private enum Keys {
        static let mirror = "goodnotes.clipboard.mirror.v197"
        static let mirrorKind = "goodnotes.clipboard.mirror.kind.v197"
        static let lastChangeCount = "goodnotes.clipboard.changeCount.v197"
    }

    private let defaults: UserDefaults
    private var cachedMirror: Payload?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Writing

    /// Copies app objects and replaces the pasteboard contents.
    func copy(_ payload: Payload,
              plainText: String? = nil,
              image: UIImage? = nil) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }

        let pb = UIPasteboard.general
        var items: [[String: Any]] = [[Self.appPayloadType: data]]
        if let plainText, !plainText.isEmpty {
            items[0][UTType.utf8PlainText.identifier] = plainText
        }
        if let image, let png = image.pngData() {
            items[0][UTType.png.identifier] = png
        }
        pb.setItems(items, options: [:])

        mirror(payload)
    }

    /// Copies plain text only (still through the system pasteboard).
    func copyText(_ text: String) {
        UIPasteboard.general.string = text
        clearMirror()
    }

    /// Copies an image only.
    func copyImage(_ image: UIImage) {
        UIPasteboard.general.image = image
        clearMirror()
    }

    // MARK: - Reading

    /// The app objects currently on the pasteboard, if any.
    func currentPayload() -> Payload? {
        let pb = UIPasteboard.general
        if let data = pb.data(forPasteboardType: Self.appPayloadType) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let payload = try? decoder.decode(Payload.self, from: data) {
                mirror(payload)
                return payload
            }
        }
        // Fallback: the pasteboard was cleared by the system (app relaunch, memory pressure,
        // another app overwriting and then clearing). If it still holds the change count we last
        // wrote, our mirror is still the truth.
        if pb.changeCount == defaults.integer(forKey: Keys.lastChangeCount),
           let mirrored = mirroredPayload() {
            return mirrored
        }
        return nil
    }

    /// True when *something* pasteable is available (app objects, text or an image).
    func canPasteAnything() -> Bool {
        if currentPayload() != nil { return true }
        let pb = UIPasteboard.general
        if pb.hasStrings || pb.hasImages || pb.hasURLs { return true }
        return false
    }

    /// Plain text currently on the pasteboard (from any app).
    var availableText: String? {
        let s = UIPasteboard.general.string
        return (s?.isEmpty == false) ? s : nil
    }

    /// Image currently on the pasteboard (from any app).
    var availableImage: UIImage? {
        UIPasteboard.general.image
    }

    // MARK: - Mirror

    private func mirror(_ payload: Payload) {
        cachedMirror = payload
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(payload) {
            defaults.set(data, forKey: Keys.mirror)
            defaults.set(UIPasteboard.general.changeCount, forKey: Keys.lastChangeCount)
        }
    }

    private func clearMirror() {
        cachedMirror = nil
        defaults.removeObject(forKey: Keys.mirror)
        defaults.set(UIPasteboard.general.changeCount, forKey: Keys.lastChangeCount)
    }

    private func mirroredPayload() -> Payload? {
        if let cachedMirror { return cachedMirror }
        guard let data = defaults.data(forKey: Keys.mirror) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try? decoder.decode(Payload.self, from: data)
        cachedMirror = payload
        return payload
    }
}
