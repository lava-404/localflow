import Foundation

/// Dictionary corrections and snippet expansion. Replaced spans are swapped for `[[n]]`
/// placeholders so later stages (and the language model) cannot alter them.
enum Protect {
    static func boundaryPattern(for phrase: String, allowTrailingContraction: Bool = false) -> String {
        let words = phrase.split(whereSeparator: { $0.isWhitespace }).map { Rx.escape(String($0)) }
        let body = words.joined(separator: #"\s+"#)
        // Not touching letters/digits/underscore on either side; leave n't contractions alone.
        return #"(?<![\p{L}\p{N}_])"# + body + #"(?![\p{L}\p{N}_])(?!['’]t\b)"#
    }

    static func token(_ index: Int) -> String { "[[\(index)]]" }

    static func applySnippets(_ s: String, snippets: [Snippet], tokens: inout [String]) -> String {
        var t = s
        let usable = snippets
            .filter { !$0.trigger.trimmed.isEmpty && !$0.text.isEmpty }
            .sorted { $0.trigger.count > $1.trigger.count }
        for sn in usable {
            let trigger = sn.trigger.trimmed
            // Whole dictation is just the trigger (plus ASR punctuation): expand verbatim.
            let bare = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?;:"))
            if bare.caseInsensitiveCompare(trigger) == .orderedSame {
                tokens.append(sn.text)
                return token(tokens.count - 1)
            }
            let pattern = boundaryPattern(for: trigger)
            let text = sn.text
            t = Rx.replace(t, pattern) { _, _ in
                tokens.append(text)
                return token(tokens.count - 1)
            }
        }
        return t
    }

    static func applyDictionary(_ s: String, entries: [DictionaryEntry], tokens: inout [String]) -> String {
        var pairs: [(from: String, to: String)] = []
        for e in entries {
            let w = e.word.trimmed
            guard !w.isEmpty else { continue }
            for m in e.misheard {
                let f = m.trimmed
                if !f.isEmpty { pairs.append((f, w)) }
            }
        }
        pairs.sort { $0.from.count > $1.from.count }
        var t = s
        for p in pairs {
            let pattern = boundaryPattern(for: p.from)
            let to = p.to
            t = Rx.replace(t, pattern) { _, _ in
                tokens.append(to)
                return token(tokens.count - 1)
            }
        }
        return t
    }

    static func restore(_ s: String, tokens: [String]) -> String {
        guard !tokens.isEmpty else { return s }
        return Rx.replace(s, #"\[\[(\d+)\]\]"#) { m, ns in
            let idx = Int(ns.substring(with: m.range(at: 1))) ?? -1
            return (idx >= 0 && idx < tokens.count) ? tokens[idx] : ns.substring(with: m.range)
        }
    }
}
