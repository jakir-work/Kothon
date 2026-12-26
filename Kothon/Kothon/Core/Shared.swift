import Foundation
import os

// Types shared by the app and the kothon-cli test tool.

let log = Logger(subsystem: "app.kothon.Kothon", category: "kothon")

enum AppPaths {
    static var support: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kothon", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static var lastRecording: URL { support.appendingPathComponent("last-recording.wav") }
    static var history: URL { support.appendingPathComponent("history.json") }
    static var dictionary: URL { support.appendingPathComponent("dictionary.json") }
    static var corrections: URL { support.appendingPathComponent("corrections.json") }
    static var style: URL { support.appendingPathComponent("style.json") }
}

/// One word or phrase the user cares about.
struct DictionaryEntry: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// What should appear in the text (e.g. "Figma", "Kothon").
    var term: String
    /// Optional: what the transcript tends to contain instead (e.g. "ফিগমা", "btw").
    /// When set, `heard` is replaced with `term`.
    var heard: String? = nil
    /// Learned automatically from corrections (shown with ✨).
    var auto: Bool = false
}

enum Tone: String, Codable, CaseIterable, Sendable {
    case casual, neutral, professional
    var label: String { rawValue.capitalized }
}

enum CleanupLevel: String, Codable, CaseIterable, Sendable {
    case off, light, standard
    var label: String {
        switch self {
        case .off: "Off (raw)"
        case .light: "Light"
        case .standard: "Standard"
        }
    }
}

/// The user's writing style profile (PRD §7.5 P1b).
struct StyleProfile: Codable, Equatable, Sendable {
    var tone: Tone = .casual
    var cleanup: CleanupLevel = .standard
    /// Write Bangla in Latin letters ("Banglish") instead of Bengali script.
    var banglish: Bool = false
    /// Keep Bangla discourse words like "মানে", "আসলে" even when they sound like fillers.
    var keepBanglaFillers: Bool = false
    /// Free-form notes, e.g. "I write 'ok' not 'okay'".
    var notes: String = ""
}

/// A (raw → final) pair saved when the user corrects a result (PRD §7.5 P2).
struct CorrectionPair: Codable, Hashable, Sendable {
    var raw: String
    var fixed: String
    var date = Date()
}

enum ScriptStats {
    /// Share of Bengali letters among Bengali + Latin letters (0…1). nil if neither.
    static func bengaliRatio(_ s: String) -> Double? {
        var bn = 0, latin = 0
        for u in s.unicodeScalars {
            if (0x0980 ... 0x09FF).contains(u.value) { bn += 1 }
            else if u.properties.isAlphabetic && u.isASCII { latin += 1 }
        }
        let total = bn + latin
        return total == 0 ? nil : Double(bn) / Double(total)
    }

    static func wordCount(_ s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace }).count
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
