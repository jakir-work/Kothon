import Foundation

/// Deterministic clean-up that runs before (and instead of, when skipped) the local model.
/// PRD §6.2 layer 3 and §7.4 step 1.
struct PrePass: Sendable {
    var dictionary: [DictionaryEntry] = []
    var keepBanglaFillers = false

    // Letters or combining marks — used instead of \b so Bengali words get proper boundaries.
    private static let L = "[\\p{L}\\p{M}\\p{N}]"
    private static func word(_ alternatives: String) -> String {
        "(?<!\(L))(?:\(alternatives))(?!\(L))"
    }

    /// Vocal fillers that never carry meaning.
    private static let englishFillers = word("u+m+|u+h+m*|uhm+|hm+|mm+|e+r+m+|erm")
    private static let banglaVocalFillers = word("উ+ম+|উ+হ+|হু+ম+|আ+ঁ+|এ+ঁ+|অ্যা+")
    /// Bangla discourse words that are often (not always) fillers.
    private static let banglaSoftFillers = word("মানে|আসলে")

    /// English words commonly written in Bengali script by speech engines → English spelling.
    /// Grows from the user's dictionary (entries whose `heard` is in Bengali script).
    static let backTransliteration: [String: String] = [
        "এপিআই": "API", "এআই": "AI", "ইউআই": "UI", "ইউএক্স": "UX", "এসইও": "SEO",
        "ভিজ্যুয়াল": "visual", "ভিজুয়াল": "visual", "ডিজাইন": "design", "ডিজাইনার": "designer",
        "ফিচার": "feature", "অ্যাপ": "app", "এপ": "app", "অ্যাপস": "apps", "ওয়েবসাইট": "website",
        "ক্লায়েন্ট": "client", "প্রজেক্ট": "project", "মিটিং": "meeting", "ইমেইল": "email",
        "ইমেল": "email", "ফাইল": "file", "ফোল্ডার": "folder", "লিংক": "link", "লিঙ্ক": "link",
        "আপডেট": "update", "ভার্সন": "version", "টেস্ট": "test", "প্রম্পট": "prompt",
        "মডেল": "model", "ডেটা": "data", "ডাটা": "data", "সার্ভার": "server", "কোড": "code",
        "ফিগমা": "Figma", "ওয়েবফ্লো": "Webflow", "গুগল": "Google", "চ্যাটজিপিটি": "ChatGPT",
        "ক্লড": "Claude", "জেমিনি": "Gemini", "ইউটিউব": "YouTube", "ফেসবুক": "Facebook",
        "হোয়াটসঅ্যাপ": "WhatsApp", "স্ল্যাক": "Slack", "নোশন": "Notion", "ম্যাক": "Mac",
        "ওকে": "okay", "ডেডলাইন": "deadline", "টাস্ক": "task", "রিভিউ": "review",
        "ফিডব্যাক": "feedback", "ইন্টিগ্রেশন": "integration", "ল্যান্ডিং": "landing", "পেজ": "page",
    ]
    /// Bangla suffixes that may be glued to an English word ("ফাইলটা" → "file টা").
    private static let banglaSuffixes = ["গুলোতে", "গুলোকে", "গুলোর", "গুলো", "গুলা", "টাতে", "টাকে", "টার", "টাও", "টা", "টি", "টিতে",
                                         "এর", "েরও", "ের", "র", "কে", "তে", "েও", "ে", "য়", "ও", "ই"]

    func run(_ input: String) -> String {
        var s = input.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmed

        // 1. Vocal fillers (with any comma that followed them).
        s = s.replacingOccurrences(of: Self.englishFillers + "[,،]?\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: Self.banglaVocalFillers + "[,]?\\s*", with: "", options: .regularExpression)
        if !keepBanglaFillers {
            // Only the obvious case: the same soft filler repeated ("মানে মানে").
            s = s.replacingOccurrences(of: "(" + Self.banglaSoftFillers + ")(?:[, ]+\\1)+", with: "$1", options: .regularExpression)
        }

        // 2. Stuttered repeats: "I I", "the the", "আমি আমি". Bangla reduplication ("আস্তে আস্তে")
        //    is grammatical, so Bengali words are only de-duplicated for common stutter words.
        s = s.replacingOccurrences(
            of: "(?<![\\p{L}\\p{M}])([A-Za-z']+)(?:\\s+\\1)+(?![\\p{L}\\p{M}])",
            with: "$1", options: [.regularExpression, .caseInsensitive])
        let stutterBn = "আমি|তুমি|আপনি|আমরা|সে|ও|এটা|ওটা|এই|ওই|যে|কিন্তু|তো|আর|মানে|আসলে"
        s = s.replacingOccurrences(of: "(?<![\\p{L}\\p{M}])(\(stutterBn))(?:\\s+\\1)+(?![\\p{L}\\p{M}])",
                                   with: "$1", options: .regularExpression)

        // 3. English words that came back in Bengali script → Latin (with Bangla suffix kept).
        //    The user's own multi-word fixes go first, before single words are converted.
        for e in dictionary {
            guard let heard = e.heard?.trimmed, heard.contains(" "), ScriptStats.bengaliRatio(heard) ?? 0 > 0.5 else { continue }
            s = s.replacingOccurrences(of: Self.word(NSRegularExpression.escapedPattern(for: heard)),
                                       with: NSRegularExpression.escapedTemplate(for: e.term), options: .regularExpression)
        }
        for (bn, en) in Loanwords.phrases {
            s = s.replacingOccurrences(of: Self.word(bn), with: en, options: .regularExpression)
        }
        s = backTransliterate(s)

        // 4. Dictionary replacements ("heard" → "term").
        for entry in dictionary {
            guard let heard = entry.heard?.trimmed, !heard.isEmpty else { continue }
            let pattern = "(?<![\\p{L}\\p{M}])" + NSRegularExpression.escapedPattern(for: heard) + "(?![\\p{L}\\p{M}])"
            s = s.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: entry.term),
                                       options: [.regularExpression, .caseInsensitive])
        }

        // 5. Tidy spacing and punctuation.
        // A sentence that ended up all English ends with "." rather than "।".
        if let re = try? NSRegularExpression(pattern: "()([^.?!।]+)।") {
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let body = Range(m.range(at: 2), in: s), let whole = Range(m.range, in: s),
                      s[body].contains(where: { $0.isLetter }),
                      !s[body].unicodeScalars.contains(where: { (0x0980...0x09FF).contains($0.value) }) else { continue }
                s.replaceSubrange(whole, with: String(s[whole].dropLast()) + ".")
            }
        }
        s = s.replacingOccurrences(of: "\\s+([,.!?;:।])", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "([,;:])(?=[^\\s\\d])", with: "$1 ", options: .regularExpression)
        s = s.replacingOccurrences(of: "^[,;:\\s]+", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression).trimmed
        if let first = s.first, first.isASCII, first.isLowercase {
            s = first.uppercased() + s.dropFirst()
        }
        // An English word starting a new sentence ("right? so …" → "right? So …").
        if let re = try? NSRegularExpression(pattern: "(?<=[.?!।] )[a-z]") {
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                if let r = Range(m.range, in: s) { s.replaceSubrange(r, with: s[r].uppercased()) }
            }
        }
        return s
    }

    /// The built-in list plus the larger loanword list, and the same keyed by folded spelling.
    private static let allLoanwords = backTransliteration.merging(Loanwords.bengaliToEnglish) { mine, _ in mine }
    private static let allFolded = Loanwords.foldedMap(allLoanwords)
    private static let trailingPunct = ",.!?;:।\"'”’)"

    private func backTransliterate(_ s: String) -> String {
        var map = Self.allLoanwords
        var folded = Self.allFolded
        for e in dictionary where e.heard.map({ ScriptStats.bengaliRatio($0) ?? 0 > 0.5 }) == true {
            map[e.heard!.trimmed] = e.term
            folded[Loanwords.fold(e.heard!.trimmed)] = e.term
        }
        /// Exact spelling first, then any spelling variant (3+ letters only, so short Bangla words are safe).
        func lookup(_ w: String) -> String? {
            if let e = map[w] { return e }
            return w.count >= 3 ? folded[Loanwords.fold(w)] : nil
        }
        /// English endings written in Bengali: টেস্টিং → testing, আপলোডেড → uploaded, ডিজাইনস → designs.
        func lookupInflected(_ w: String) -> String? {
            if let e = lookup(w) { return e }
            let ws = Array(w.unicodeScalars)
            for (ending, add) in [("িং", "ing"), ("েড", "ed"), ("স", "s")] {
                let es = Array(ending.unicodeScalars)
                guard ws.count > es.count + 2, Array(ws.suffix(es.count)) == es else { continue }
                var v = String.UnicodeScalarView(); v.append(contentsOf: ws.dropLast(es.count))
                let stem = String(v)
                guard stem.count >= 2, let base = lookup(stem), base.first?.isLowercase == true,
                      !base.contains(" ") else { continue }
                if add == "s" { return base.hasSuffix("s") ? nil : base + "s" }
                return base.hasSuffix("e") ? String(base.dropLast()) + add : base + add
            }
            return nil
        }
        func split(_ raw: String) -> (String, String) {
            var token = raw, trailing = ""
            while let last = token.last, Self.trailingPunct.contains(last) {
                trailing = String(last) + trailing
                token.removeLast()
            }
            return (token, trailing)
        }

        // Pass 1: content words (with any Bangla suffix kept).
        var tokens = s.split(separator: " ", omittingEmptySubsequences: false).map { tokenSub -> String in
            let (token, trailing) = split(String(tokenSub))
            if let english = lookupInflected(token) { return english + trailing }
            // Compare Unicode scalars: a Bangla vowel sign is part of the previous grapheme.
            let ts = Array(token.unicodeScalars)
            for suffix in Self.banglaSuffixes {
                let ss = Array(suffix.unicodeScalars)
                guard ts.count > ss.count, Array(ts.suffix(ss.count)) == ss else { continue }
                var view = String.UnicodeScalarView()
                view.append(contentsOf: ts.dropLast(ss.count))
                let stem = String(view)
                // A dependent vowel sign can't stand alone after a space: "ফাইলে" → "file এ".
                let shown = ["ে": "এ", "ের": "এর", "েরও": "এরও", "েও": "এও", "য়": "এ"][suffix] ?? suffix
                if let english = lookupInflected(stem) { return english + " " + shown + trailing }
            }
            return token + trailing
        }

        // Pass 2: short function words, only next to an English word ("good ফর capture" → "good for capture").
        func isEnglish(_ i: Int) -> Bool {
            guard tokens.indices.contains(i), let c = tokens[i].first else { return false }
            return c.isASCII && c.isLetter
        }
        for _ in 0..<3 {
            var changed = false
            for i in tokens.indices {
                let (token, trailing) = split(tokens[i])
                guard let english = Loanwords.functionWords[token] else { continue }
                // Don't reach across a sentence end.
                let prevOK = isEnglish(i - 1) && !(tokens[i - 1].last.map { ".?!।".contains($0) } ?? false)
                let nextOK = trailing.isEmpty && isEnglish(i + 1)
                if prevOK || nextOK { tokens[i] = english + trailing; changed = true }
            }
            if !changed { break }
        }
        return tokens.joined(separator: " ")
    }
}
