import Foundation

/// Post-checks on the local model's output (PRD §7.4 step 3).
/// If any check fails the pipeline falls back to the pre-pass text.
struct RefineGuards: Sendable {
    var protectedTerms: [String] = []
    var maxEditRatio = 0.40
    var lengthRange = 0.55 ... 1.20
    var maxScriptShift = 0.15

    enum Verdict: Equatable, Sendable {
        case accept
        case reject(String)
    }

    func check(input: String, output: String) -> Verdict {
        let a = input.trimmed, b = output.trimmed
        if b.isEmpty { return .reject("empty output") }

        let lenRatio = Double(b.count) / Double(max(a.count, 1))
        if !lengthRange.contains(lenRatio) {
            return .reject(String(format: "length ratio %.2f", lenRatio))
        }

        let edit = Self.normalizedEditDistance(a.lowercased(), b.lowercased())
        if edit > maxEditRatio { return .reject(String(format: "edit distance %.2f", edit)) }

        if let ra = ScriptStats.bengaliRatio(a), let rb = ScriptStats.bengaliRatio(b),
           abs(ra - rb) > maxScriptShift {
            return .reject(String(format: "script shift %.2f→%.2f", ra, rb))
        }

        let outLower = b.lowercased()
        for token in protectedTokens(in: a) where !outLower.contains(token.lowercased()) {
            return .reject("lost protected token “\(token)”")
        }

        // Bangla words may be removed (fillers, repeats) but never changed or invented:
        // a small model easily alters verb endings and pronouns (আমি→আমা, বলছিলাম→বলছি).
        let changed = Self.bengaliWords(b).subtracting(Self.bengaliWords(a))
        if !changed.isEmpty {
            return .reject("changed Bangla: \(changed.prefix(3).joined(separator: ", "))")
        }

        let added = newContentWords(input: a, output: b)
        if added.count > max(2, ScriptStats.wordCount(a) / 8) {
            return .reject("new words: \(added.prefix(4).joined(separator: ", "))")
        }
        return .accept
    }

    /// Numbers, URLs, emails, @handles, dictionary terms and Latin-script words of 2+ letters
    /// that look technical (contain a capital or digit, or are in the dictionary).
    func protectedTokens(in s: String) -> [String] {
        var out: [String] = []
        let patterns = [
            "https?://\\S+", "[\\w.+-]+@[\\w-]+\\.[\\w.]+", "@\\w+",
            "\\d+(?:[.,:]\\d+)*",
            "(?<![\\p{L}])[A-Za-z]*[A-Z][A-Za-z0-9]*[A-Z0-9][A-Za-z0-9]*(?![\\p{L}])", // API, iOS, GPT4, ChatGPT
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            let ns = s as NSString
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out.append(ns.substring(with: m.range))
            }
        }
        for t in protectedTerms where s.range(of: t, options: .caseInsensitive) != nil { out.append(t) }
        return out
    }

    private func newContentWords(input: String, output: String) -> [String] {
        let words: (String) -> [String] = {
            $0.lowercased().components(separatedBy: CharacterSet.letters.union(.nonBaseCharacters).inverted)
                .filter { $0.count > 2 }
        }
        let inSet = Set(words(input))
        let allowed: Set<String> = ["the", "and", "that", "this", "with", "for", "are", "was", "but", "you", "its", "it's",
                                    "এবং", "আর", "যে", "তাই", "কিন্তু", "করে", "হয়", "হবে", "আছে", "তা"]
        return words(output).filter { w in
            !inSet.contains(w) && !allowed.contains(w)
                // allow inflections of an input word (shared 4-char prefix)
                && !inSet.contains(where: { $0.count >= 4 && w.count >= 4 && $0.prefix(4) == w.prefix(4) })
        }
    }

    static func bengaliWords(_ s: String) -> Set<String> {
        Set(s.components(separatedBy: CharacterSet.letters.union(.nonBaseCharacters).inverted)
            .filter { w in w.unicodeScalars.contains { (0x0980 ... 0x09FF).contains($0.value) } })
    }

    static func normalizedEditDistance(_ a: String, _ b: String) -> Double {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        if x.isEmpty || y.isEmpty { return x.count == y.count ? 0 : 1 }
        var prev = Array(0 ... y.count), cur = Array(repeating: 0, count: y.count + 1)
        for i in 1 ... x.count {
            cur[0] = i
            for j in 1 ... y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return Double(prev[y.count]) / Double(max(x.count, y.count))
    }
}
