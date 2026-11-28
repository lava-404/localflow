import Foundation

/// Deterministic text-refinement pipeline.
///
///   raw ASR text
///     -> prepare():  press-enter command, snippets, dictionary, backtrack, fillers, spoken punctuation
///     -> (optional local LLM polish, validated by `OutputValidator`)
///     -> finalize(): lists, capitalisation, context-aware start/end handling, final period, spacing
public enum TextRefiner {

    public static func refine(_ raw: String, options: RefineOptions) -> RefinedText {
        let p = prepare(raw, options: options)
        return finalize(p.text, prepared: p, options: options)
    }

    // MARK: Stage 1

    public static func prepare(_ raw: String, options: RefineOptions) -> PreparedText {
        var t = Rx.replace(raw, #"\s+"#, with: " ").trimmed
        var pressEnter = false
        if options.enablePressEnterCommand {
            let pattern = #"(^|[\s,.;:!?])press enter[.!?]*\s*$"#
            if Rx.matches(t, pattern) {
                t = Rx.replace(t, pattern, with: "").trimmed
                t = Rx.replace(t, #"[,;:]+$"#, with: "")
                pressEnter = true
            }
        }
        var tokens: [String] = []
        t = Protect.applySnippets(t, snippets: options.snippets, tokens: &tokens)
        t = Protect.applyDictionary(t, entries: options.dictionary, tokens: &tokens)
        if options.cleanup != .none {
            t = Backtrack.apply(t)
            t = Fillers.apply(t, medium: options.cleanup == .medium)
            t = SpokenPunctuation.apply(t)
        }
        return PreparedText(text: t, tokens: tokens, pressEnter: pressEnter)
    }

    /// Whether the local language model is worth running for this text.
    public static func shouldPolish(_ text: String, options: RefineOptions) -> Bool {
        guard options.cleanup != .none, !options.plainMode, !text.contains("\n") else { return false }
        let minWords = options.cleanup == .medium ? 4 : 6
        return text.wordCount >= minWords
    }

    // MARK: Stage 3

    public static func finalize(_ text: String, prepared: PreparedText, options: RefineOptions) -> RefinedText {
        var t = text.trimmed
        if options.cleanup == .none {
            t = Protect.restore(t, tokens: prepared.tokens)
            return RefinedText(text: surroundingSpace(t, options: options), pressEnter: prepared.pressEnter)
        }
        t = tidy(t)
        if !options.plainMode { t = ListBuilder.apply(t) }
        t = fixPronounI(t)
        let protected = protectedWords(options)
        if options.style == .veryCasual && !options.plainMode {
            t = mapSentenceStarts(t) { w in lowercaseUnlessProtected(w, protected) }
        } else {
            t = mapSentenceStarts(t) { $0.capitalizingFirstLetter() }
        }
        t = applyStartCase(t, options: options, protected: protected)
        if !options.plainMode { t = finalPunctuation(t, options: options) }
        t = Protect.restore(t, tokens: prepared.tokens)
        t = surroundingSpace(t, options: options)
        return RefinedText(text: t, pressEnter: prepared.pressEnter)
    }

    // MARK: Helpers

    static func tidy(_ s: String) -> String {
        var t = s
        t = Rx.replace(t, #"[ \t]{2,}"#, with: " ")
        t = Rx.replace(t, #"\s+([,.;:!?])"#, with: "$1")
        t = Rx.replace(t, #"([,;])(?=[A-Za-z])"#, with: "$1 ")
        t = Rx.replace(t, #"([a-z][.?!])(?=[A-Z][a-z])"#, with: "$1 ", options: [])
        t = Rx.replace(t, #",{2,}"#, with: ",")
        return t.trimmed
    }

    static func fixPronounI(_ s: String) -> String {
        Rx.replace(s, #"(?<![\w'’])i(?=$|[\s,;:!?'’]|\.(?:\s|$))"#, with: "I", options: [])
    }

    static func protectedWords(_ options: RefineOptions) -> Set<String> {
        var set = Set<String>()
        for e in options.dictionary { for w in e.word.split(separator: " ") { set.insert(String(w).lowercased()) } }
        for w in options.userName.split(separator: " ") { set.insert(String(w).lowercased()) }
        return set
    }

    /// Apply `transform` to the first word of every sentence (start of text, after .!? and after newlines).
    static func mapSentenceStarts(_ s: String, _ transform: (String) -> String) -> String {
        Rx.replace(s, #"(^|[.!?]["”')\]]*\s+|\n+\s*)(\[\[\d+\]\]|[A-Za-z][A-Za-z'’]*)"#, options: []) { m, ns in
            let prefix = ns.substring(with: m.range(at: 1))
            let word = ns.substring(with: m.range(at: 2))
            if word.hasPrefix("[[") { return prefix + word }
            return prefix + transform(word)
        }
    }

    static func lowercaseUnlessProtected(_ word: String, _ protected: Set<String>) -> String {
        if word == "I" || word.hasPrefix("I'") || word.hasPrefix("I’") { return word }
        let chars = Array(word)
        if chars.count > 1, chars[1].isUppercase { return word }          // acronyms (AI, NASA)
        if protected.contains(word.lowercased()) { return word }
        return word.lowercased()
    }

    static func isCJK(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xAC00...0xD7AF).contains(v)
    }

    static func applyStartCase(_ s: String, options: RefineOptions, protected: Set<String>) -> String {
        let before = options.beforeText
        guard !before.trimmed.isEmpty else { return s }
        let trimmedEnd = before.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
        guard let c = trimmedEnd.last else { return s }
        if c.isNewline { return s }
        if ".!?".contains(c) { return s }
        if "\"”')]".contains(c), trimmedEnd.dropLast().last.map({ ".!?".contains($0) }) == true { return s }
        let lastLine = trimmedEnd.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        if Rx.matches(lastLine.trimmed, #"^(?:[-*•–]|\d+[.)])$"#) { return s }
        // Continuing mid-sentence: lowercase the first word unless it is a proper noun / acronym / "I".
        guard let firstWord = s.split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "’" || $0 == "[" || $0 == "]" || $0.isNumber) }).first.map(String.init),
              !firstWord.hasPrefix("[[") else { return s }
        if firstWord == "I" || firstWord.hasPrefix("I'") || firstWord.hasPrefix("I’") { return s }
        let chars = Array(firstWord)
        if chars.count > 1, chars[1].isUppercase { return s }
        if protected.contains(firstWord.lowercased()) { return s }
        return s.lowercasingFirstLetter()
    }

    static func countSentences(_ s: String) -> Int {
        let n = Rx.all(s, #"[.!?]+(?:\s|$)"#).count
        let endsWithTerminal = Rx.matches(s, #"[.!?]\s*$"#)
        return max(1, endsWithTerminal ? n : n + 1)
    }

    static func finalPunctuation(_ s: String, options: RefineOptions) -> String {
        if s.contains("\n") { return s }
        guard options.selectedText.isEmpty else { return s }
        guard Rx.matches(s, #"(?:\.|…)\s*$"#) else { return s }
        let lineAfter = String(options.afterText.prefix(while: { !$0.isNewline }))
        // Cursor sits directly in front of an existing word (no space): we are mid-sentence, so no final period.
        let insertingBeforeWord = lineAfter.first.map { $0.isLetter || $0.isNumber } ?? false
        let hasTerminalAfter = lineAfter.contains(where: { ".!?".contains($0) })
        let strip = { Rx.replace(s, #"(?:\.|…)+\s*$"#, with: "") }
        if insertingBeforeWord { return strip() }
        let sentences = countSentences(s)
        switch options.style {
        case .formal: return s
        case .casual: return (sentences <= 10 && !hasTerminalAfter) ? strip() : s
        case .veryCasual: return hasTerminalAfter ? s : strip()
        case .excited:
            if Rx.matches(s, #"[^.]\.\s*$"#) { return Rx.replace(s, #"\.\s*$"#, with: "!") }
            return s
        case .neutral:
            return (options.category.isMessaging && sentences <= 2 && !hasTerminalAfter) ? strip() : s
        }
    }

    /// Space between the new text and its surroundings (never in front of punctuation or after an opening bracket).
    static func surroundingSpace(_ s: String, options: RefineOptions) -> String {
        guard !s.isEmpty else { return s }
        var out = s
        if let last = options.beforeText.last, let first = out.first {
            let noSpaceBefore = last.isWhitespace || last.isNewline || "([{“\"'‘".contains(last) || isCJK(last) || isCJK(first)
            if !noSpaceBefore && !".,;:!?)”]".contains(first) { out = " " + out }
        }
        if let first = options.afterText.prefix(while: { !$0.isNewline }).first, (first.isLetter || first.isNumber), !isCJK(first),
           let last = out.last, !last.isWhitespace {
            out += " "
        }
        return out
    }
}
