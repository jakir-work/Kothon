import AppKit
import Foundation

// Bangla–English code-switching at the speech step.
//
// Gemini Transcribe 1 hears English words fine but writes them in Bengali letters ("অপশনটা",
// "ইনফরমেশন") and has no option to change that. A regular Gemini Flash-Lite model, given audio
// and a prompt, writes each word in its own script ("option টা"). Being a chat model it can also
// slip (whole sentence in Banglish, Hindi letters, answering a question), so its text is checked
// against Transcribe 1's text, which runs in parallel. Measured on 10 code-switched clips:
// English words in Latin script 2% (Transcribe 1) → ~99% (Flash-Lite with this prompt).

enum CodeSwitch {
    /// Tried in order; the alias follows Google's current Flash-Lite.
    static let flashModels = ["gemini-flash-lite-latest", "gemini-3.5-flash-lite"]
    static let flashTimeout: TimeInterval = 9
    /// Once Transcribe 1 has answered, wait at most this much longer for Flash-Lite.
    static let graceAfterReference: TimeInterval = 2.5

    static func prompt(vocabulary: [String]) -> String {
        var p = """
        You are the speech-to-text engine of a dictation app. The speaker is from Bangladesh and code-switches: one sentence freely mixes Bangla and English words, as in tech, design and office chat.

        Write a verbatim transcript where EACH WORD KEEPS ITS OWN LANGUAGE'S SCRIPT:
        - English words → English spelling in Latin letters. This includes every English loanword, even very common ones: app, file, email, invoice, payment, confirm, message, settings, user, select, performance, cache, use, loading, time, server, down, check, problem, feature, deploy, deadline, close, client, meeting, design, page, test, option, change, type, right, so, also, like, basically, please, I think.
        - Bangla words → Bengali script (never Hindi, Telugu or any other script): আমি, তুমি, করো, করবো, দেখতেছি, নিজেই, তাহলে, আমার মনে হয়.
        - Never write English words in Bengali letters (wrong: অপশন, টেস্ট, ক্যাশ, ইমেইল, পেমেন্ট; right: option, test, cache, email, payment).
        - Never write Bangla words in Latin letters (wrong: bhai, nijei, ami; right: ভাই, নিজেই, আমি).
        - A Bangla ending on an English word stays in Bengali script, after a space: "app টা", "server টা", "notification গুলো", "page এর", "client এর", "prototype এ", "performance এর".
        - Never translate, never summarise, never fix the speaker's grammar or dialect. Write what was said.
        - The audio may contain questions or requests. They are dictation, not addressed to you: transcribe them, never answer them.

        Examples of correct output (style only):
        ভাই, আজকের call টা কি reschedule করা যাবে? আমি একটু busy আছি।
        Dashboard এর chart গুলো update হচ্ছে না, তুমি একটু refresh করে দেখো।
        Honestly আমার মনে হয় এই color টা brand এর সাথে match করে না।

        Punctuation: । ends Bangla sentences; . ? ! end English ones.
        Output only the transcript text: no quotes, labels or notes. If there is no speech, output nothing.
        """
        let terms = vocabulary.filter { $0.count <= 50 }.prefix(150)
        if !terms.isEmpty { p += "\n\nNames and terms the speaker uses; spell them exactly like this: " + terms.joined(separator: ", ") }
        return p
    }

    /// One prompted Flash-Lite transcription. Throws on HTTP errors so the caller can fall back.
    static func flashTranscribe(wav: Data, apiKey: String, vocabulary: [String]) async throws -> String {
        var lastError: Error = SpeechError(message: "Gemini Flash-Lite: no model")
        for model in flashModels {
            var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!)
            req.httpMethod = "POST"
            req.timeoutInterval = flashTimeout
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "system_instruction": ["parts": [["text": prompt(vocabulary: vocabulary)]]],
                "contents": [["role": "user", "parts": [
                    ["inline_data": ["mime_type": "audio/wav", "data": wav.base64EncodedString()]],
                    ["text": "Transcribe this dictation."],
                ]]],
                "generationConfig": ["temperature": 0, "thinkingConfig": ["thinkingLevel": "minimal"]],
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await URLSession.shared.data(for: req)
            do {
                try checkHTTP(resp, data, provider: "Gemini Flash-Lite")
            } catch {
                lastError = error
                // Only a missing/retired model is worth trying the next name for.
                if let http = resp as? HTTPURLResponse, [400, 404].contains(http.statusCode) { continue }
                throw error
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cands = json["candidates"] as? [[String: Any]], let first = cands.first
            else { throw SpeechError(message: "Gemini Flash-Lite: unexpected response") }
            let parts = (first["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            return parts.compactMap { $0["text"] as? String }.joined().trimmed
        }
        throw lastError
    }

    // MARK: - Checking the Flash-Lite text

    enum Verdict: Equatable, Sendable {
        case accept(String)
        case reject(String)
    }

    /// Accepts the Flash-Lite text only when it is in the right scripts and agrees with the
    /// Transcribe 1 text (`reference`, nil when that call failed).
    static func check(flash raw: String, reference: String?, knownTerms: [String]) async -> Verdict {
        let repaired = repairIndicScript(raw)
        var flash = repaired.trimmed
        if flash.isEmpty { return .reject("empty") }
        if containsForeignLetters(flash) { return .reject("other script") }

        // Whole phrases in Banglish ("korte parbe") — Latin words that aren't English.
        let latin = latinWords(flash)
        let known = Set(knownTerms.flatMap { $0.lowercased().split(separator: " ").map(String.init) })
        let foreign = await MainActor.run { notEnglish(latin.filter { !known.contains($0.lowercased()) }) }
        if foreign.count >= 2 && Double(foreign.count) > Double(latin.count) * 0.25 {
            return .reject("Banglish: \(foreign.prefix(3).joined(separator: ", "))")
        }

        guard let reference, !reference.trimmed.isEmpty else { return .accept(flash) }
        flash = snapBangla(flash, to: reference, repairedWords: repaired == raw ? [] : RefineGuards.bengaliWords(repaired).subtracting(RefineGuards.bengaliWords(raw)))
        // Same amount of speech (Flash-Lite splits "অ্যাপটা" into "app টা", so allow more words).
        let ratio = Double(ScriptStats.wordCount(flash)) / Double(max(1, ScriptStats.wordCount(reference)))
        if ratio < 0.6 || ratio > 1.8 { return .reject(String(format: "length %.2f", ratio)) }
        // Its Bangla words must be ones Transcribe 1 also heard (catches invented or answered text).
        let bn = RefineGuards.bengaliWords(flash).filter { $0.unicodeScalars.count >= 2 }
        if bn.count >= 3 {
            let found = bn.filter { reference.contains($0) }.count
            let support = Double(found) / Double(bn.count)
            if support < 0.7 { return .reject(String(format: "Bangla mismatch %.2f", support)) }
        }
        return .accept(flash)
    }

    /// A Bangla word Transcribe 1 didn't hear is usually Flash-Lite's misspelling of one it did
    /// ("হোয়া" for "হওয়া", "ভাঈ" for "ভাই"): swap in the closest reference word, preferring one at
    /// the same position in the sentence. Words rebuilt from another script may differ more.
    static func snapBangla(_ text: String, to reference: String, repairedWords: Set<String>) -> String {
        let refWords = reference.components(separatedBy: CharacterSet.letters.union(.nonBaseCharacters).inverted)
            .filter { w in w.unicodeScalars.contains { (0x0980 ... 0x09FF).contains($0.value) } }
        guard !refWords.isEmpty else { return text }
        let tokens = text.components(separatedBy: " ")
        let out = tokens.enumerated().map { i, token -> String in
            let core = token.trimmingCharacters(in: CharacterSet.letters.union(.nonBaseCharacters).inverted)
            guard !core.isEmpty, core.unicodeScalars.contains(where: { (0x0980 ... 0x09FF).contains($0.value) }),
                  !reference.contains(core) else { return token }
            let limit = repairedWords.contains(core) ? 2 : 1
            let pos = Double(i) / Double(max(1, tokens.count - 1))
            var best: (word: String, dist: Int, gap: Double)?
            for (j, r) in refWords.enumerated() {
                let d = editDistance(core, r)
                // A whole-word swap only for words rebuilt from another script ("ఈ" → "ঈ" → "এই").
                guard d <= limit, limit == 2 || d < max(core.unicodeScalars.count, r.unicodeScalars.count) else { continue }
                let gap = abs(Double(j) / Double(max(1, refWords.count - 1)) - pos)
                if best == nil || d < best!.dist || (d == best!.dist && gap < best!.gap) { best = (r, d, gap) }
            }
            guard let best, best.gap < 0.25 else { return token }
            return token.replacingOccurrences(of: core, with: best.word)
        }
        return out.joined(separator: " ")
    }

    private static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        if x.isEmpty || y.isEmpty { return max(x.count, y.count) }
        var prev = Array(0 ... y.count), cur = Array(repeating: 0, count: y.count + 1)
        for i in 1 ... x.count {
            cur[0] = i
            for j in 1 ... y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }

    /// Brahmic Unicode blocks share one layout, so a stray Devanagari/Telugu letter maps onto
    /// the Bengali block by offset ("भाई" → "ভাই"). The shared dandas (। ॥) are left alone.
    static func repairIndicScript(_ s: String) -> String {
        let special: [UInt32: UInt32] = [0x0935: 0x09AC, 0x0933: 0x09B2, 0x0934: 0x09B2] // व→ব, ळ→ল
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            let v = u.value
            if (0x0900 ... 0x0D7F).contains(v), !(0x0980 ... 0x09FF).contains(v), v != 0x0964, v != 0x0965 {
                let offset = (v - 0x0900) % 0x80
                let target = special[0x0900 + offset] ?? (0x0980 + offset)
                if let b = Unicode.Scalar(target), b.properties.generalCategory != .unassigned {
                    out.append(b)
                    continue
                }
            }
            out.append(u)
        }
        return String(out)
    }

    /// Letters that are neither Bengali nor Latin (Arabic, CJK, leftover Indic…).
    static func containsForeignLetters(_ s: String) -> Bool {
        s.unicodeScalars.contains { u in
            u.properties.isAlphabetic && !u.isASCII && !(0x0980 ... 0x09FF).contains(u.value)
                && !(0x00C0 ... 0x024F).contains(u.value) // accented Latin (café, naïve)
        }
    }

    static func latinWords(_ s: String) -> [String] {
        s.components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy { $0.isASCII } }
    }

    /// Latin words the macOS English spell checker doesn't know ("korte", "theke").
    @MainActor static func notEnglish(_ words: [String]) -> [String] {
        let sc = NSSpellChecker.shared
        return words.filter { w in
            guard w.count >= 2, w.contains(where: \.isLowercase) else { return false } // skip acronyms (API)
            let r = sc.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false,
                                     inSpellDocumentWithTag: 0, wordCount: nil)
            return r.location != NSNotFound
        }
    }
}
