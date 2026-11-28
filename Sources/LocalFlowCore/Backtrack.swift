import Foundation

/// Self-correction handling. Deliberately conservative: it only acts on explicit cancel phrases and on
/// "slot" corrections where the replaced and replacing value are the same kind (number, weekday, month).
enum Backtrack {
    static let cancel = #"(?:scratch that|strike that|never ?mind|forget that|cancel that|delete that|ignore that)"#

    static let numWords = "zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred"
    static let numSlot = #"(?:\d+(?:[.,:]\d+)?(?:\s?(?:a\.?m\.?|p\.?m\.?|%|percent))?|(?:\#(numWords))(?:[\s-](?:\#(numWords)))*(?:\s?(?:a\.?m\.?|p\.?m\.?|percent))?)"#
    static let daySlot = "monday|tuesday|wednesday|thursday|friday|saturday|sunday"
    static let monthSlot = "january|february|march|april|may|june|july|august|september|october|november|december"
    static let trigger = #"(?:(?:no,?\s+)?wait,?(?:\s+no,?)?|no,?\s+actually|actually|i mean|or rather|make that|sorry|no)"#

    static func apply(_ s: String) -> String {
        var t = applyCancel(s)
        for slot in [numSlot, "(?:\(daySlot))", "(?:\(monthSlot))"] {
            let pattern = #"(?<![\w.:])(?:"# + slot + #")\s*[,.]?\s*"# + trigger + #"\s*[,.]?\s*("# + slot + #")(?![\w])"#
            t = Rx.replace(t, pattern) { m, ns in ns.substring(with: m.range(at: 1)) }
        }
        return t
    }

    static func applyCancel(_ s: String) -> String {
        var t = s
        for _ in 0..<6 {
            let pattern = #"(^|[,.;!?]\s+|\s+)"# + cancel + #"(?=\s*[,.;!?]|\s*$)"#
            guard let m = Rx.all(t, pattern).first else { break }
            let ns = t as NSString
            var prefix = ns.substring(to: m.range.location)
            var suffix = ns.substring(from: m.range.location + m.range.length)
            suffix = Rx.replace(suffix, #"^[\s,.;!?]+"#, with: "")
            // The abandoned thought is the last sentence-in-progress of the prefix.
            prefix = Rx.replace(prefix, #"[\s,;:.!?]+$"#, with: "")
            var keep = ""
            if let last = Rx.all(prefix, #"[.!?]\s+"#).last {
                keep = (prefix as NSString).substring(to: last.range.location + last.range.length)
            }
            t = keep + suffix
            t = t.trimmingCharacters(in: .whitespaces)
        }
        return t
    }
}

enum Fillers {
    static let filler = #"(?:um+|uh+|uhm+|erm+|er|hmm+)"#

    static func apply(_ s: String, medium: Bool) -> String {
        var t = s
        t = Rx.replace(t, #"(,\s*)?\b"# + filler + #"\b([,.!?])?"#) { m, ns in
            let lead = m.range(at: 1).location != NSNotFound
            let trail = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ""
            if trail == "." || trail == "!" || trail == "?" { return trail }
            if lead && trail == "," { return "," }
            return ""
        }
        // Stutters: repeated function words and repeated two-word phrases.
        t = Rx.replace(t, #"\b(i|a|the|to|and|we|it|is|in|of|so|but|you|my|he|she|they|or|if|on|at|do|be|as|an)\b(?:[,\s]+\1\b)+"#, with: "$1")
        t = Rx.replace(t, #"\b((\w+)\s+(\w+))\s+\1\b"#, with: "$1")
        if medium {
            t = Rx.replace(t, #",\s*(?:you know|i mean|like)\s*,"#, with: ",")
            t = Rx.replace(t, #"(^|[.!?]\s+)(?:you know|i mean),\s*"#, with: "$1")
            t = Rx.replace(t, #"\b(?:basically|literally),?\s*"#, with: "")
        }
        return cleanup(t)
    }

    static func cleanup(_ s: String) -> String {
        var t = s
        t = Rx.replace(t, #"\s+([,.!?;:])"#, with: "$1")
        t = Rx.replace(t, #",\s*,+"#, with: ",")
        t = Rx.replace(t, #"([.!?])\s*,"#, with: "$1")
        t = Rx.replace(t, #"^[,\s]+"#, with: "")
        t = Rx.replace(t, #"[ \t]{2,}"#, with: " ")
        return t.trimmingCharacters(in: .whitespaces)
    }
}

enum SpokenPunctuation {
    enum Kind { case punct, dash, newline, open, close }
    struct Mark { let phrase: String; let out: String; let kind: Kind }

    static let marks: [Mark] = [
        Mark(phrase: "full stop|period", out: ".", kind: .punct),
        Mark(phrase: "comma", out: ",", kind: .punct),
        Mark(phrase: "question mark", out: "?", kind: .punct),
        Mark(phrase: "exclamation (?:point|mark)", out: "!", kind: .punct),
        Mark(phrase: "semi-?colon", out: ";", kind: .punct),
        Mark(phrase: "colon", out: ":", kind: .punct),
        Mark(phrase: "em dash|long dash", out: "—", kind: .dash),
        Mark(phrase: "new paragraph", out: "\n\n", kind: .newline),
        Mark(phrase: "new line|newline", out: "\n", kind: .newline),
        Mark(phrase: "open (?:paren|parenthesis|bracket)", out: "(", kind: .open),
        Mark(phrase: "close (?:paren|parenthesis|bracket)", out: ")", kind: .close),
        Mark(phrase: "open quote|begin quote", out: "“", kind: .open),
        Mark(phrase: "close quote|end quote|unquote", out: "”", kind: .close),
    ]

    /// Words that, right before a mark word, mean the speaker is talking *about* the mark.
    static let discourse: Set<String> = [
        "the", "a", "an", "this", "that", "that's", "remove", "delete", "add", "insert", "use", "put",
        "no", "my", "your", "our", "every", "each", "any", "another", "extra", "missing", "without",
        "with", "one", "per", "first", "second", "last", "next", "single", "double", "to", "of",
    ]
    static let periodNextGuard: Set<String> = ["of", "in", "during", "between", "when"]

    static func apply(_ s: String) -> String {
        var t = s
        for mark in marks {
            let lead: String
            let trail: String
            switch mark.kind {
            case .punct, .dash, .newline: lead = #"[,.;:!?]?\s*"#; trail = #"[,.;:!?]*\s*"#
            case .open: lead = #"\s*"#; trail = #"[,]?\s*"#
            case .close: lead = #"[,.;:!?]?\s*"#; trail = #"[,]?\s*"#
            }
            let pattern = lead + #"\b(?:"# + mark.phrase + #")\b"# + trail
            t = Rx.replace(t, pattern) { m, ns in
                let original = ns.substring(with: m.range)
                let before = ns.substring(to: m.range.location)
                let after = ns.substring(from: m.range.location + m.range.length)
                let prevWord = before.split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "’") }).last.map { String($0).lowercased() } ?? ""
                if discourse.contains(prevWord) { return original }
                if mark.out == ".", let next = after.split(whereSeparator: { !$0.isLetter }).first, periodNextGuard.contains(String(next).lowercased()) { return original }
                let hasMore = !after.trimmed.isEmpty
                switch mark.kind {
                case .punct: return mark.out + (hasMore ? " " : "")
                case .dash: return mark.out
                case .newline: return mark.out
                case .open: return (before.isEmpty || before.hasSuffix("\n") ? "" : " ") + mark.out
                case .close: return mark.out + (hasMore ? " " : "")
                }
            }
        }
        t = Rx.replace(t, #"[ \t]+\n"#, with: "\n")
        t = Rx.replace(t, #"\n[ \t]+"#, with: "\n")
        t = Rx.replace(t, #"[ \t]{2,}"#, with: " ")
        t = Rx.replace(t, #"([\(“])\s+"#, with: "$1")
        t = Rx.replace(t, #"\s+([\)”])"#, with: "$1")
        return t.trimmingCharacters(in: .whitespaces)
    }
}
