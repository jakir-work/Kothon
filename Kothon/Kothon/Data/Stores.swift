import Foundation
import Observation
import Security
import ServiceManagement

// MARK: - Settings (UserDefaults)

enum ClipboardMode: String, CaseIterable {
    case historyOnly, copyToClipboard
    var title: String { self == .historyOnly ? "Keep results only in History" : "Copy to system clipboard" }
}

@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    var providerOrder: [ProviderID] { didSet { save("providerOrder", providerOrder.map(\.rawValue)) } }
    var enabledProviders: Set<ProviderID> { didSet { save("enabledProviders", enabledProviders.map(\.rawValue)) } }
    var appleLocale: String { didSet { save("appleLocale", appleLocale) } }
    var triggerKey: TriggerKey { didSet { save("triggerKey", triggerKey.rawValue) } }
    var pasteShortcut: PasteShortcut { didSet { save("pasteShortcut", pasteShortcut.rawValue) } }
    var micUID: String? { didSet { save("micUID", micUID) } }
    /// Default: results live only in Kothon's History; the system clipboard is never touched.
    var clipboardMode: ClipboardMode { didSet { save("clipboardMode", clipboardMode.rawValue) } }
    var sounds: Bool { didSet { save("sounds", sounds) } }
    var showPillWhenIdle: Bool { didSet { save("showPillWhenIdle", showPillWhenIdle) } }
    var showInDock: Bool { didSet { save("showInDock", showInDock) } }
    var historyDays: Int { didSet { save("historyDays", historyDays) } } // 0 = keep forever, -1 = don't keep
    var refineTimeout: Double { didSet { save("refineTimeout", refineTimeout) } }
    var rawModeApps: [String] { didSet { save("rawModeApps", rawModeApps) } } // bundle ids
    var appearance: String { didSet { save("appearance", appearance) } } // dark | light | system
    var checkForUpdates: Bool { didSet { save("checkForUpdates", checkForUpdates) } }
    var onboarded: Bool { didSet { save("onboarded", onboarded) } }

    private init() {
        let order = (d.stringArray(forKey: "providerOrder") ?? []).compactMap(ProviderID.init(rawValue:))
        providerOrder = Set(order) == Set(ProviderID.allCases) ? order : [.gemini, .elevenlabs, .apple]
        enabledProviders = Set((d.stringArray(forKey: "enabledProviders") ?? ["gemini", "elevenlabs", "apple"])
            .compactMap(ProviderID.init(rawValue:)))
        appleLocale = d.string(forKey: "appleLocale") ?? "bn-IN"
        triggerKey = TriggerKey(rawValue: d.string(forKey: "triggerKey") ?? "") ?? .rightOption
        pasteShortcut = PasteShortcut(rawValue: d.string(forKey: "pasteShortcut") ?? "") ?? .controlOptionV
        micUID = d.string(forKey: "micUID")
        clipboardMode = ClipboardMode(rawValue: d.string(forKey: "clipboardMode") ?? "") ?? .historyOnly
        sounds = d.object(forKey: "sounds") as? Bool ?? true
        showPillWhenIdle = d.object(forKey: "showPillWhenIdle") as? Bool ?? true
        showInDock = d.object(forKey: "showInDock") as? Bool ?? true
        historyDays = d.object(forKey: "historyDays") as? Int ?? 30
        refineTimeout = d.object(forKey: "refineTimeout") as? Double ?? 6
        rawModeApps = d.stringArray(forKey: "rawModeApps")
            ?? ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.apple.dt.Xcode"]
        appearance = d.string(forKey: "appearance") ?? "dark"
        checkForUpdates = d.object(forKey: "checkForUpdates") as? Bool ?? true
        onboarded = d.bool(forKey: "onboarded")
    }

    private func save(_ key: String, _ value: Any?) { d.set(value, forKey: key) }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { log.error("Launch at login: \(error.localizedDescription, privacy: .public)") }
        }
    }
}

// MARK: - JSON file store helper

@MainActor
private func loadJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder.iso.decode(T.self, from: data)
}

@MainActor
private func saveJSON<T: Encodable>(_ value: T, to url: URL) {
    do { try JSONEncoder.iso.encode(value).write(to: url, options: [.atomic, .completeFileProtection]) }
    catch { log.error("Save \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)") }
}

extension JSONEncoder {
    static let iso: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
}
extension JSONDecoder {
    static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

// MARK: - History

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var appName: String?
    var raw: String
    var prePass: String
    var final: String
    var provider: ProviderID?
    var pasted: Bool
    var note: String = ""
    var audioSeconds: Double = 0
    var sttSeconds: Double = 0
    var refineSeconds: Double = 0
    var usedModel = false
    var edited = false
}

@MainActor @Observable
final class HistoryStore {
    static let shared = HistoryStore()
    private(set) var entries: [HistoryEntry] = []

    private init() {
        entries = loadJSON([HistoryEntry].self, from: AppPaths.history) ?? []
        prune()
    }

    func add(_ e: HistoryEntry) {
        if AppSettings.shared.historyDays < 0 { return }
        entries.insert(e, at: 0)
        prune()
        persist()
    }

    func update(_ e: HistoryEntry) {
        guard let i = entries.firstIndex(where: { $0.id == e.id }) else { return }
        entries[i] = e
        persist()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    func deleteAll() {
        entries.removeAll()
        persist()
    }

    private func prune() {
        let days = AppSettings.shared.historyDays
        if days > 0 {
            let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
            entries.removeAll { $0.date < cutoff }
        }
    }

    private func persist() { saveJSON(entries, to: AppPaths.history) }

    var wordsToday: Int {
        entries.filter { Calendar.current.isDateInToday($0.date) }.reduce(0) { $0 + ScriptStats.wordCount($1.final) }
    }
    var wordsTotal: Int { entries.reduce(0) { $0 + ScriptStats.wordCount($1.final) } }
    var wordsPerMinute: Int {
        let recent = entries.prefix(50).filter { $0.audioSeconds > 2 }
        let secs = recent.reduce(0) { $0 + $1.audioSeconds }
        guard secs > 0 else { return 0 }
        return Int(Double(recent.reduce(0) { $0 + ScriptStats.wordCount($1.final) }) / secs * 60)
    }
}

// MARK: - Dictionary, corrections, style

@MainActor @Observable
final class PersonalStore {
    static let shared = PersonalStore()

    var dictionary: [DictionaryEntry] { didSet { saveJSON(dictionary, to: AppPaths.dictionary) } }
    var style: StyleProfile { didSet { saveJSON(style, to: AppPaths.style) } }
    private(set) var corrections: [CorrectionPair]

    private init() {
        dictionary = loadJSON([DictionaryEntry].self, from: AppPaths.dictionary)
            ?? ["Kothon", "Figma", "Webflow", "ChatGPT", "Claude", "API", "AI"].map { DictionaryEntry(term: $0) }
        style = loadJSON(StyleProfile.self, from: AppPaths.style) ?? StyleProfile()
        corrections = loadJSON([CorrectionPair].self, from: AppPaths.corrections) ?? []
    }

    /// What one History edit taught Kothon, for the confirmation line under the entry.
    struct Lesson { var learned: [String] = []; var waiting: [String] = [] }

    /// Save a correction, review what changed and learn word rules from it (PRD §7.5 P1/P2).
    /// - Bengali-script English fixed to Latin (ব্রিডার → breeder) is learned from this one edit.
    /// - Other swaps ("cart" → "card") are learned once the same fix has been made twice.
    /// Learned rules are ✨ Dictionary entries: the pre-pass applies them and Gemini gets them as vocabulary.
    /// The pair itself is also kept as an example for the local model (`CorrectionRetriever`).
    @discardableResult
    func learn(from original: String, to fixed: String) -> Lesson {
        guard original.trimmed != fixed.trimmed, !fixed.trimmed.isEmpty else { return Lesson() }
        corrections.append(CorrectionPair(raw: original, fixed: fixed.trimmed))
        if corrections.count > 2000 { corrections.removeFirst(corrections.count - 2000) }
        saveJSON(corrections, to: AppPaths.corrections)
        return learnRules(from: CorrectionLearner.changes(from: original, to: fixed))
    }

    private func learnRules(from changes: [CorrectionLearner.Change]) -> Lesson {
        var lesson = Lesson()
        for c in changes {
            let label = "\(c.heard) → \(c.term)"
            let seen = c.learnAtOnce ? 1 : corrections.filter { pair in
                CorrectionLearner.changes(from: pair.raw, to: pair.fixed).contains {
                    $0.heard.lowercased() == c.heard.lowercased() && $0.term == c.term
                }
            }.count
            guard c.learnAtOnce || seen >= 2 else { lesson.waiting.append(label); continue }
            if let i = dictionary.firstIndex(where: { $0.heard?.lowercased() == c.heard.lowercased() }) {
                // The user's newest fix for the same word wins.
                if dictionary[i].term != c.term { dictionary[i].term = c.term; dictionary[i].auto = true }
            } else {
                dictionary.append(DictionaryEntry(term: c.term, heard: c.heard, auto: true))
            }
            lesson.learned.append(label)
        }
        return lesson
    }

    /// One-time pass over corrections saved before the word-diff learner existed.
    func relearnSavedCorrectionsOnce() {
        let flag = "learner.v2.replayed"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        for pair in corrections {
            _ = learnRules(from: CorrectionLearner.changes(from: pair.raw, to: pair.fixed))
        }
    }

    func clearCorrections() {
        corrections.removeAll()
        saveJSON(corrections, to: AppPaths.corrections)
    }
}

// MARK: - Keychain

enum KeyVault {
    private static let service = "app.kothon.Kothon"

    static func get(_ p: ProviderID) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: p.rawValue, kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Stores (or, with nil/empty, deletes) a key. Returns true when the Keychain accepted the change.
    @discardableResult
    static func set(_ p: ProviderID, _ key: String?) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: p.rawValue]
        SecItemDelete(base as CFDictionary)
        guard let key = key?.trimmed, !key.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// "••••ab12" — enough to recognise which key is saved without showing it.
    static func masked(_ p: ProviderID) -> String? {
        guard let k = get(p), !k.isEmpty else { return nil }
        return "••••" + String(k.suffix(4))
    }

    static func has(_ p: ProviderID) -> Bool { get(p) != nil }
}
