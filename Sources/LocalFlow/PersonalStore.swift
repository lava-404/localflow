import Foundation
import LocalFlowCore

struct PersonalData: Codable, Equatable {
    var dictionary: [DictionaryEntry] = []
    var snippets: [Snippet] = []
}

@MainActor
final class PersonalStore: ObservableObject {
    static let shared = PersonalStore()

    @Published var data: PersonalData {
        didSet { if data != oldValue { JSONStore.save(data, to: AppPaths.personalFile) } }
    }

    private init() {
        data = JSONStore.load(PersonalData.self, from: AppPaths.personalFile) ?? PersonalData()
    }

    /// Returns an error message if the entry is invalid.
    func addWord(_ word: String, misheard: [String]) -> String? {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return "Enter a word or phrase." }
        guard w.count <= 60 else { return "Keep it under 60 characters." }
        if data.dictionary.contains(where: { $0.word.caseInsensitiveCompare(w) == .orderedSame }) { return "That word is already in your dictionary." }
        if data.snippets.contains(where: { $0.trigger.caseInsensitiveCompare(w) == .orderedSame }) { return "A snippet already uses that phrase." }
        let m = misheard.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        data.dictionary.append(DictionaryEntry(word: w, misheard: m))
        return nil
    }

    func addSnippet(trigger: String, text: String) -> String? {
        let t = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "Enter a spoken trigger." }
        guard t.count <= 60 else { return "Triggers can be up to 60 characters." }
        guard !text.isEmpty else { return "Enter the text to insert." }
        guard text.count <= 4000 else { return "Snippets can be up to 4,000 characters." }
        if data.snippets.contains(where: { $0.trigger.caseInsensitiveCompare(t) == .orderedSame }) { return "That trigger already exists." }
        if data.dictionary.contains(where: { $0.word.caseInsensitiveCompare(t) == .orderedSame }) { return "A dictionary word already uses that phrase." }
        data.snippets.append(Snippet(trigger: t, text: text))
        return nil
    }

    /// Words used to bias the speech recogniser.
    var biasWords: [String] { data.dictionary.map(\.word) }
}
