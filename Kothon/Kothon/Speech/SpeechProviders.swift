import AVFoundation
import Foundation
import Speech

// MARK: - Common types (PRD §8.2)

struct SpeechOptions: Sendable {
    /// BCP-47 codes, primary first. Kothon always declares both languages (PRD §6.2 layer 1).
    var languages = ["bn-BD", "en-US"]
    /// Dictionary terms used for vocabulary biasing (PRD §6.2 layer 2).
    var vocabulary: [String] = []
}

enum ProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case gemini, elevenlabs, apple
    var id: String { rawValue }
    var name: String {
        switch self {
        case .gemini: "Gemini (Bangla + English)"
        case .elevenlabs: "ElevenLabs Scribe v3"
        case .apple: "Apple on-device (offline)"
        }
    }
    var needsKey: Bool { self != .apple }
    var keyURL: URL? {
        switch self {
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .elevenlabs: URL(string: "https://elevenlabs.io/app/settings/api-keys")
        case .apple: nil
        }
    }
    var privacyNote: String {
        switch self {
        case .gemini: "Audio is sent to Google. On the free tier Google may use it to improve its products, and humans may review it."
        case .elevenlabs: "Audio is sent to ElevenLabs for transcription."
        case .apple: "Nothing leaves your Mac. Backup only: writes Bangla in Latin letters (Banglish) and misses more English words."
        }
    }
    var summary: String {
        switch self {
        case .gemini: "Free tier · Transcribe 1 + Flash-Lite together: English words stay English, Bangla stays Bangla"
        case .elevenlabs: "4.5 h free, then ≈ $0.20/h · Bengali + English in their own scripts"
        case .apple: "Free · offline · runs on the Neural Engine"
        }
    }
}

protocol SpeechProvider: Sendable {
    var id: ProviderID { get }
    func transcribe(wav: Data, options: SpeechOptions) async throws -> String
    /// Text plus a short note for History (which path was used and why).
    func transcribeWithNote(wav: Data, options: SpeechOptions) async throws -> (text: String, note: String?)
}

extension SpeechProvider {
    func transcribeWithNote(wav: Data, options: SpeechOptions) async throws -> (text: String, note: String?) {
        (try await transcribe(wav: wav, options: options), nil)
    }
}

struct SpeechError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

// MARK: - Gemini: Transcribe 1 + prompted Flash-Lite in parallel (see CodeSwitch.swift)

struct GeminiTranscriber: SpeechProvider {
    let id = ProviderID.gemini
    var apiKey: String

    func transcribe(wav: Data, options: SpeechOptions) async throws -> String {
        try await transcribeWithNote(wav: wav, options: options).text
    }

    /// Both calls run at once, so this takes as long as Transcribe 1 alone (~3 s).
    /// Flash-Lite's text wins when it passes `CodeSwitch.check`; otherwise Transcribe 1's text
    /// is used and the pre-pass turns its Bengali-script English back into English.
    func transcribeWithNote(wav: Data, options: SpeechOptions) async throws -> (text: String, note: String?) {
        let key = apiKey, vocab = options.vocabulary
        let flashTask = Task {
            try await withTimeout(CodeSwitch.flashTimeout) {
                try await CodeSwitch.flashTranscribe(wav: wav, apiKey: key, vocabulary: vocab)
            }
        }
        defer { flashTask.cancel() }
        let ref = await capture { try await transcribeOne(wav: wav, options: options) }
        // Don't let a slow Flash-Lite call make dictation slower than Transcribe 1 by much.
        let flash: Result<String, Error> = if case .success = ref {
            await capture { try await withTimeout(CodeSwitch.graceAfterReference) { try await flashTask.value } }
        } else {
            await capture { try await flashTask.value }
        }
        let refText = try? ref.get()
        switch flash {
        case .success(let f):
            switch await CodeSwitch.check(flash: f, reference: refText, knownTerms: vocab) {
            case .accept(let text): return (text, "Flash-Lite ✓")
            case .reject(let why):
                log.info("Flash-Lite rejected: \(why, privacy: .public)")
                if let refText { return (refText, "Flash-Lite rejected (\(why))") }
                throw SpeechError(message: "Gemini: Flash-Lite rejected (\(why)) and Transcribe 1 failed")
            }
        case .failure(let e):
            let why = e is TimeoutError ? "timed out" : e.localizedDescription
            return (try ref.get(), "Flash-Lite failed: \(String(why.prefix(80)))")
        }
    }

    /// Gemini Transcribe 1 alone (Interactions API, inline audio, verbatim mode).
    private func transcribeOne(wav: Data, options: SpeechOptions) async throws -> String {
        var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var config: [String: Any] = [
            "language_codes": options.languages,
            "mode": ["type": "verbatim"], // Kothon's own refiner does the clean-up
        ]
        let vocab = Array(options.vocabulary.prefix(1000))
        if !vocab.isEmpty { config["custom_vocabulary"] = vocab }
        let body: [String: Any] = [
            "model": "gemini-transcribe-1",
            "input": [["type": "audio", "data": wav.base64EncodedString(), "mime_type": "audio/wav"]],
            "generation_config": ["transcription_config": config],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try checkHTTP(resp, data, provider: "Gemini")
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SpeechError(message: "Gemini: unexpected response")
        }
        if let t = json["output_text"] as? String { return t.trimmed }
        // Interactions response: steps[].content[] where type == "text"
        var parts: [String] = []
        for step in json["steps"] as? [[String: Any]] ?? [] where (step["type"] as? String) != "user_input" {
            for c in step["content"] as? [[String: Any]] ?? [] where c["type"] as? String == "text" {
                if let t = c["text"] as? String { parts.append(t) }
            }
        }
        for o in json["outputs"] as? [[String: Any]] ?? [] {
            if let t = o["text"] as? String { parts.append(t) }
        }
        return parts.joined(separator: " ").trimmed
    }
}

// MARK: - ElevenLabs Scribe v3 (batch, Bengali + secondary English, keyterms)

struct ElevenLabsTranscriber: SpeechProvider {
    let id = ProviderID.elevenlabs
    var apiKey: String

    func transcribe(wav: Data, options: SpeechOptions) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        var form = MultipartForm()
        form.field("model_id", "scribe_v3")
        form.field("language_code", "ben")
        form.field("secondary_language_codes", "eng")
        form.field("tag_audio_events", "false")
        form.field("timestamps_granularity", "none")
        // keyterms cost +20%; >100 terms adds a 20 s minimum — keep it small.
        for term in options.vocabulary.prefix(100) where term.count <= 50 { form.field("keyterms", term) }
        form.file("file", filename: "audio.wav", mime: "audio/wav", data: wav)
        req.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        req.httpBody = form.finish()
        let (data, resp) = try await URLSession.shared.data(for: req)
        try checkHTTP(resp, data, provider: "ElevenLabs")
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String
        else { throw SpeechError(message: "ElevenLabs: unexpected response") }
        return text.trimmed
    }
}

// MARK: - Apple on-device (SpeechAnalyzer + SpeechTranscriber, macOS 26+)

struct AppleTranscriber: SpeechProvider {
    let id = ProviderID.apple
    var localeID = "bn-IN"

    func transcribe(wav: Data, options: SpeechOptions) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kothon-\(UUID().uuidString).wav")
        try wav.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let locale = Locale(identifier: localeID)
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw SpeechError(message: "Apple on-device speech doesn't support \(localeID)")
        }
        let transcriber = SpeechTranscriber(locale: supported, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall() // one-time language download
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task { () -> String in
            var text = ""
            for try await r in transcriber.results where r.isFinal {
                text += String(r.text.characters)
            }
            return text
        }
        let file = try AVAudioFile(forReading: url)
        if let end = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: end)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collector.value.trimmed
    }
}

// MARK: - Provider chain with fallback (PRD §8.2)

struct ProviderChain: Sendable {
    var providers: [any SpeechProvider]
    var timeout: TimeInterval = 15

    struct Output: Sendable {
        var text: String
        var provider: ProviderID
        var errors: [String]
        var note: String? = nil
    }

    func transcribe(wav: Data, options: SpeechOptions) async throws -> Output {
        var errors: [String] = []
        for p in providers {
            do {
                let r = try await withTimeout(timeout) { try await p.transcribeWithNote(wav: wav, options: options) }
                if r.text.trimmed.isEmpty {
                    errors.append("\(p.id.name): empty result")
                    continue
                }
                return Output(text: r.text, provider: p.id, errors: errors, note: r.note)
            } catch is TimeoutError {
                errors.append("\(p.id.name): timed out")
            } catch {
                errors.append("\(p.id.name): \(error.localizedDescription)")
            }
        }
        throw SpeechError(message: errors.isEmpty ? "No speech provider is turned on." : errors.joined(separator: "\n"))
    }
}

// MARK: - Helpers

/// Runs an async throwing operation and keeps its outcome, so two calls can run side by side.
func capture<T: Sendable>(_ op: @Sendable () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await op()) } catch { return .failure(error) }
}

func checkHTTP(_ resp: URLResponse, _ data: Data, provider: String) throws {
    guard let http = resp as? HTTPURLResponse else { return }
    guard (200 ..< 300).contains(http.statusCode) else {
        var detail = String(data: data.prefix(400), encoding: .utf8) ?? ""
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let e = json["error"] as? [String: Any], let m = e["message"] as? String { detail = m }
            else if let d = json["detail"] as? [String: Any], let m = d["message"] as? String { detail = m }
            else if let m = json["detail"] as? String { detail = m }
        }
        throw SpeechError(message: "\(provider) error \(http.statusCode): \(detail)")
    }
}

struct MultipartForm {
    let boundary = "kothon-\(UUID().uuidString)"
    private var body = Data()
    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func field(_ name: String, _ value: String) {
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
    }

    mutating func file(_ name: String, filename: String, mime: String, data: Data) {
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n".data(using: .utf8)!)
    }

    mutating func finish() -> Data {
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }
}

enum WAV {
    /// 16-bit PCM mono WAV from Float32 samples.
    static func encode(_ samples: [Float], sampleRate: Int = 16000) -> Data {
        var d = Data()
        let dataBytes = samples.count * 2
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + dataBytes))
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(dataBytes))
        d.reserveCapacity(d.count + dataBytes)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * Float(Int16.max))
            u16(UInt16(bitPattern: v))
        }
        return d
    }
}
