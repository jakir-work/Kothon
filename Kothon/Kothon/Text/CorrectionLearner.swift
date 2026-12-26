import Foundation

/// Reviews one History edit (before → after), works out what changed word by word,
/// and turns clear mishearing fixes into word rules ("heard" → "term") for future dictations.
enum CorrectionLearner {
    /// One changed span: what the transcript had, and what the user typed instead.
    struct Change: Equatable, Sendable {
        var heard: String
        var term: String
        /// Bengali-script English word(s) rewritten in Latin letters: learned from one edit.
        /// Anything else (e.g. "cart" → "card") could be a one-off, so it waits for a second sighting.
        var learnAtOnce: Bool
    }

    static let maxSpanWords = 3

    /// The word rules this edit suggests (insertions, deletions and long rewrites are skipped).
    static func changes(from before: String, to after: String) -> [Change] {
        let a = tokens(before), b = tokens(after)
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var out: [Change] = []
        for (ra, rb) in hunks(a.map(\.key), b.map(\.key)) {
            guard !ra.isEmpty, !rb.isEmpty else { continue }
            let heardWords = ra.map { a[$0].clean }, termWords = rb.map { b[$0].clean }
            // Short spans only, except a word-for-word Bengali-letters → English fix of a whole phrase
            // ("ব্রিডার মেম্বার অ্যান্ড প্রফেশনাল" → "breeder member and professional").
            let wordForWordTransliteration = ra.count == rb.count && ra.count <= 8
                && heardWords.allSatisfy(isAllBengali) && !termWords.contains(where: hasBengali)
            guard wordForWordTransliteration || (ra.count <= maxSpanWords && rb.count <= maxSpanWords) else { continue }
            // Same number of words → learn each word on its own, so it also helps in other sentences.
            // A short or double-meaning Bangla word (ইট, মোর, টু) is never a rule on its own: the whole
            // phrase is learned instead ("মেক ইট মোর শর্টার" → "make it more shorter").
            var pairs: [([String], [String], Int)] = []
            if heardWords.count == termWords.count {
                var unsafe = false
                for (k, (h, t)) in zip(heardWords, termWords).enumerated() {
                    if isAllBengali(h), !hasBengali(t), !safeAlone(h) { unsafe = true; continue }
                    pairs.append(([h], [t], rb[k]))
                }
                if unsafe, heardWords.count > 1 { pairs.append((heardWords, termWords, rb[0])) }
            } else {
                pairs = [(heardWords, termWords, rb[0])]
            }
            for (h, t, firstB) in pairs {
                let heard = h.joined(separator: " "), raw = t.joined(separator: " ")
                guard !heard.isEmpty, !raw.isEmpty, heard.lowercased() != raw.lowercased(),
                      heard.contains(where: \.isLetter), raw.contains(where: \.isLetter) else { continue }
                let term = sentenceStartCaseRemoved(raw, startsSentence: b[firstB].startsSentence)
                let bengaliToLatin = isAllBengali(heard) && !hasBengali(term)
                let change = Change(heard: heard, term: term, learnAtOnce: bengaliToLatin)
                if !out.contains(change) { out.append(change) }
            }
        }
        return out
    }

    // MARK: Tokens

    private struct Token { var clean: String; var key: String; var startsSentence: Bool }
    private static let punct = CharacterSet.punctuationCharacters.union(.symbols).union(CharacterSet(charactersIn: "।"))

    private static func tokens(_ s: String) -> [Token] {
        var out: [Token] = []
        var sentenceStart = true
        for w in s.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
            let clean = w.trimmingCharacters(in: punct)
            if !clean.isEmpty { out.append(Token(clean: clean, key: clean.lowercased(), startsSentence: sentenceStart)) }
            sentenceStart = w.last.map { ".?!।".contains($0) } ?? false
        }
        return out
    }

    /// "Attach" at the start of a sentence is just capitalised there; learn "attach".
    /// Names and acronyms (Figma, API, iPhone) keep their case.
    private static func sentenceStartCaseRemoved(_ s: String, startsSentence: Bool) -> String {
        guard startsSentence, let first = s.first, first.isUppercase else { return s }
        let firstWord = s.split(separator: " ").first.map(String.init) ?? s
        guard firstWord.dropFirst().allSatisfy({ !$0.isUppercase }) else { return s }
        return first.lowercased() + s.dropFirst()
    }

    /// Long enough, and not one of the words that are also everyday Bangla (see `Loanwords.functionWords`).
    private static func safeAlone(_ word: String) -> Bool {
        word.count >= 3 && Loanwords.functionWords[word] == nil
    }

    static func hasBengali(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0980 ... 0x09FF).contains($0.value) && $0.properties.isAlphabetic }
    }

    private static func isAllBengali(_ s: String) -> Bool {
        hasBengali(s) && !s.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic }
    }

    // MARK: Word diff (longest common subsequence)

    /// Index ranges that differ between `a` and `b`, in order.
    private static func hunks(_ a: [String], _ b: [String]) -> [([Int], [Int])] {
        let n = a.count, m = b.count
        var lcs = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var out: [([Int], [Int])] = []
        var i = 0, j = 0, ra: [Int] = [], rb: [Int] = []
        func flush() { if !ra.isEmpty || !rb.isEmpty { out.append((ra, rb)); ra = []; rb = [] } }
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] { flush(); i += 1; j += 1 }
            else if j < m, i == n || lcs[i][j + 1] >= lcs[i + 1][j] { rb.append(j); j += 1 }
            else { ra.append(i); i += 1 }
        }
        flush()
        return out
    }
}
