import Foundation

/// Streams microphone audio to Gemini Live transcription (`gemini-transcribe-live-1`) while the
/// user speaks, so the pill can show their words live (design: docs/superpowers/specs/2026-12-19-live-transcript-design.md).
///
/// With the bn-BD + en-US hint it writes everything in Bengali letters; the pre-pass word list then
/// turns English words back into English (engine test 2026-12-19). Text arrives as speculative
/// "interim" hypotheses and, per spoken segment, a "final" transcript that is appended.
final class GeminiLiveSession: @unchecked Sendable {
    static let model = "gemini-transcribe-live-1"
    private static let endpoint = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
    private static let chunkSamples = 1600 // 100 ms at 16 kHz

    /// Finals so far + the current interim, raw (not yet pre-passed). Called on a background thread.
    var onText: (@Sendable (String) -> Void)?

    private let apiKey: String
    private let languages: [String]
    private let vocabulary: [String]
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var ready = false
    private var ended = false
    private var pending: [Data] = []   // audio captured before the socket was ready
    private var buffer: [Float] = []   // samples waiting to fill a 100 ms chunk
    private var finals: [String] = []
    private var interim = ""
    private var lastMessage = Date()
    private var _failure: String?

    var failure: String? { lock.withLock { _failure } }

    init(apiKey: String, languages: [String] = ["bn-BD", "en-US"], vocabulary: [String] = []) {
        self.apiKey = apiKey
        self.languages = languages
        self.vocabulary = vocabulary
    }

    func start() {
        var req = URLRequest(url: URL(string: Self.endpoint)!)
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        let task = URLSession.shared.webSocketTask(with: req)
        lock.withLock { self.task = task }
        task.resume()
        var transcription: [String: Any] = ["languageCodes": languages]
        let vocab = Array(vocabulary.prefix(1000))
        if !vocab.isEmpty { transcription["customVocabulary"] = vocab }
        let setup: [String: Any] = ["setup": [
            "model": "models/\(Self.model)",
            "generationConfig": ["responseModalities": ["TEXT"]],
            "inputAudioTranscription": transcription,
        ]]
        sendJSON(setup)
        receive()
    }

    /// 16 kHz mono Float32 samples from the recorder (audio thread).
    func send(samples: [Float]) {
        var chunks: [Data] = []
        lock.withLock {
            guard !ended else { return }
            buffer.append(contentsOf: samples)
            while buffer.count >= Self.chunkSamples {
                chunks.append(Self.pcm16(buffer.prefix(Self.chunkSamples)))
                buffer.removeFirst(Self.chunkSamples)
            }
        }
        for c in chunks { sendAudio(c) }
    }

    /// Ends the audio stream and waits for the last final transcript.
    /// Returns nil if the session failed or no final text arrived in time.
    func finish(timeout: TimeInterval = 2.5) async -> String? {
        let rest: Data? = lock.withLock {
            guard !ended else { return nil }
            ended = true
            defer { buffer.removeAll() }
            return buffer.isEmpty ? nil : Self.pcm16(buffer[...])
        }
        if let rest { sendAudio(rest) }
        sendWhenReady(["realtimeInput": ["audioStreamEnd": true]])
        let stop = Date()
        defer { cancel() }
        while Date().timeIntervalSince(stop) < timeout {
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled { return nil }
            let (fail, isReady, pendingInterim, quiet, text) = lock.withLock {
                (_failure, ready, !interim.trimmed.isEmpty, Date().timeIntervalSince(max(lastMessage, stop)), Self.join(finals))
            }
            if fail != nil { return nil }
            // Done when nothing is waiting to be finalized and the socket has been quiet a moment.
            if isReady, !pendingInterim, quiet > 0.4 { return text }
        }
        return nil
    }

    func cancel() {
        let t: URLSessionWebSocketTask? = lock.withLock {
            ended = true
            defer { task = nil }
            return task
        }
        t?.cancel(with: .normalClosure, reason: nil)
    }

    // MARK: Private

    private func sendAudio(_ pcm: Data) {
        sendWhenReady(["realtimeInput": ["audio": ["data": pcm.base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]]])
    }

    /// Audio and the end marker must wait for `setupComplete`; queue them until then.
    private func sendWhenReady(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        let sendNow: Bool = lock.withLock {
            if ready { return true }
            pending.append(data)
            return false
        }
        if sendNow { sendRaw(data) }
    }

    private func sendJSON(_ obj: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: obj) { sendRaw(data) }
    }

    private func sendRaw(_ data: Data) {
        guard let t = lock.withLock({ task }) else { return }
        t.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
            if let error { self?.fail("send: \(error.localizedDescription)") }
        }
    }

    private func receive() {
        guard let t = lock.withLock({ task }) else { return }
        t.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                let closed = t.closeCode != .invalid
                let reason = t.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
                if !(self.lock.withLock { self.ended && self.task == nil }) {
                    self.fail(closed ? "closed \(t.closeCode.rawValue) \(reason)" : error.localizedDescription)
                }
            case .success(let message):
                switch message {
                case .string(let s): self.handle(Data(s.utf8))
                case .data(let d): self.handle(d)
                @unknown default: break
                }
                self.receive()
            }
        }
    }

    private func handle(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if json["setupComplete"] != nil {
            let queued: [Data] = lock.withLock {
                ready = true
                lastMessage = Date()
                defer { pending.removeAll() }
                return pending
            }
            for d in queued { sendRaw(d) }
            return
        }
        if let err = json["error"] as? [String: Any] {
            fail((err["message"] as? String) ?? "error")
            return
        }
        guard let sc = json["serverContent"] as? [String: Any] else { return }
        var changed = false
        let text: String = lock.withLock {
            lastMessage = Date()
            if let i = (sc["interimInputTranscription"] as? [String: Any])?["text"] as? String {
                interim = i
                changed = true
            }
            if let f = (sc["inputTranscription"] as? [String: Any])?["text"] as? String {
                finals.append(f)
                interim = ""
                changed = true
            }
            return Self.join(finals + [interim])
        }
        if changed { onText?(text) }
    }

    private func fail(_ why: String) {
        let first: Bool = lock.withLock {
            guard _failure == nil else { return false }
            _failure = why
            return true
        }
        if first { log.info("Gemini Live failed: \(why, privacy: .public)") }
    }

    private static func join(_ parts: [String]) -> String {
        parts.map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func pcm16<S: Sequence>(_ samples: S) -> Data where S.Element == Float {
        var d = Data()
        d.reserveCapacity(Self.chunkSamples * 2)
        for s in samples {
            var v = Int16(max(-1, min(1, s)) * 32767).littleEndian
            withUnsafeBytes(of: &v) { d.append(contentsOf: $0) }
        }
        return d
    }
}
