import Foundation

/// Turns "first X second Y third Z" / "1. X 2. Y" / "one X two Y three Z" into a numbered list.
enum ListBuilder {
    static let values: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "first": 1, "firstly": 1, "second": 2, "secondly": 2, "third": 3, "thirdly": 3, "fourth": 4, "fifth": 5,
        "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
    ]
    static let cardinalWords: Set<String> = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]

    struct Candidate { let range: NSRange; let prefix: NSRange; let marker: NSRange; let value: Int; let cardinalWord: Bool; let afterComma: Bool }

    static func apply(_ s: String) -> String {
        guard s.count > 12, !s.contains("\n") else { return s }
        let pattern = #"(^|[.!?:;,]\s+|\n\s*)(?:number\s+)?(\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|first|firstly|second|secondly|third|thirdly|fourth|fifth|sixth|seventh|eighth|ninth|tenth)\b[.):,]?\s+(?=\S)"#
        let ns = s as NSString
        var cands: [Candidate] = []
        for m in Rx.all(s, pattern) {
            let word = ns.substring(with: m.range(at: 2)).lowercased()
            let value = Int(word) ?? values[word] ?? 0
            guard value > 0 else { continue }
            let prefix = ns.substring(with: m.range(at: 1))
            cands.append(Candidate(range: m.range, prefix: m.range(at: 1), marker: m.range(at: 2), value: value,
                                   cardinalWord: cardinalWords.contains(word), afterComma: prefix.hasPrefix(",")))
        }
        guard let startIdx = cands.firstIndex(where: { $0.value == 1 }) else { return s }
        var chain = [cands[startIdx]]
        for c in cands[(startIdx + 1)...] where c.value == chain.last!.value + 1 { chain.append(c) }
        let first = chain[0]
        // Bare cardinal words ("one ... two ...") are ambiguous: demand 3 items and a sentence-level start.
        if first.cardinalWord {
            if chain.count < 3 || first.afterComma { return s }
        } else if chain.count < 2 { return s }

        var items: [String] = []
        for (i, c) in chain.enumerated() {
            let start = c.range.location + c.range.length
            let end = i + 1 < chain.count ? chain[i + 1].range.location : ns.length
            var item = ns.substring(with: NSRange(location: start, length: max(0, end - start))).trimmed
            item = Rx.replace(item, #"[\s.,;:]+$"#, with: "")
            if item.isEmpty { return s }
            items.append(item.capitalizingFirstLetter())
        }
        var intro = ns.substring(to: first.marker.location)
        intro = Rx.replace(intro, #"\s*(?:number)?\s*$"#, with: "")
        intro = Rx.replace(intro, #"[\s.,;:]+$"#, with: "")
        var out = intro.isEmpty ? "" : intro + ":\n"
        out += items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return out
    }
}
