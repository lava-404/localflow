import Foundation

enum Rx {
    static var cache: [String: NSRegularExpression] = [:]
    static let lock = NSLock()

    static func make(_ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) -> NSRegularExpression {
        let key = "\(options.rawValue)|\(pattern)"
        lock.lock(); defer { lock.unlock() }
        if let r = cache[key] { return r }
        guard let r = try? NSRegularExpression(pattern: pattern, options: options) else {
            fatalError("Invalid regex: \(pattern)")
        }
        cache[key] = r
        return r
    }

    static func replace(_ s: String, _ pattern: String, with template: String,
                        options: NSRegularExpression.Options = [.caseInsensitive]) -> String {
        let r = make(pattern, options)
        let ns = s as NSString
        return r.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }

    /// Replace each match with the result of `transform`. Matches are processed left to right.
    static func replace(_ s: String, _ pattern: String,
                        options: NSRegularExpression.Options = [.caseInsensitive],
                        transform: (_ match: NSTextCheckingResult, _ ns: NSString) -> String) -> String {
        let r = make(pattern, options)
        let ns = s as NSString
        let matches = r.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return s }
        var out = ""
        var last = 0
        for m in matches {
            if m.range.location < last { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += transform(m, ns)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    static func matches(_ s: String, _ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> Bool {
        let r = make(pattern, options)
        return r.firstMatch(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    static func all(_ s: String, _ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> [NSTextCheckingResult] {
        let r = make(pattern, options)
        return r.matches(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length))
    }

    static func escape(_ s: String) -> String { NSRegularExpression.escapedPattern(for: s) }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var wordCount: Int { split { $0.isWhitespace }.count }

    func capitalizingFirstLetter() -> String {
        guard let idx = firstIndex(where: { $0.isLetter }) else { return self }
        // Only if everything before the first letter is non-alphanumeric (quotes, brackets, bullets).
        if self[startIndex..<idx].contains(where: { $0.isNumber }) { return self }
        var s = self
        s.replaceSubrange(idx...idx, with: String(self[idx]).uppercased())
        return s
    }

    func lowercasingFirstLetter() -> String {
        guard let idx = firstIndex(where: { $0.isLetter }) else { return self }
        if self[startIndex..<idx].contains(where: { $0.isNumber }) { return self }
        var s = self
        s.replaceSubrange(idx...idx, with: String(self[idx]).lowercased())
        return s
    }
}
