import Foundation

/// How aggressively dictated text is edited.
public enum CleanupLevel: String, Codable, CaseIterable, Sendable, Identifiable {
    case none      // paste exactly what was said (dictionary + snippets still apply)
    case light     // remove fillers and stutters, fix grammar and punctuation
    case medium    // additionally edit for clarity and concision
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .none: return "None"
        case .light: return "Light"
        case .medium: return "Medium"
        }
    }
    public var detail: String {
        switch self {
        case .none: return "Pastes exactly what was recognised, mistakes included."
        case .light: return "Removes fillers and stutters, fixes grammar and punctuation. Recommended."
        case .medium: return "Also tightens wording for clarity and brevity."
        }
    }
}

public enum WritingStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case neutral, formal, casual, veryCasual, excited
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .neutral: return "Automatic"
        case .formal: return "Formal"
        case .casual: return "Casual"
        case .veryCasual: return "Very casual"
        case .excited: return "Excited"
        }
    }
}

public enum AppCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case ai, email, workMessaging, personalMessaging, document, other
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .ai: return "AI apps"
        case .email: return "Email"
        case .workMessaging: return "Work messaging"
        case .personalMessaging: return "Personal messaging"
        case .document: return "Documents"
        case .other: return "Everything else"
        }
    }
    /// Styles that make sense for the category (mirrors the research doc).
    public var allowedStyles: [WritingStyle] {
        switch self {
        case .personalMessaging, .workMessaging: return [.neutral, .formal, .casual, .veryCasual]
        case .email, .other, .document: return [.neutral, .formal, .casual, .excited]
        case .ai: return [.neutral]
        }
    }
    public var isMessaging: Bool { self == .personalMessaging || self == .workMessaging }
}

public struct DictionaryEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// The correct spelling. Also used to bias recognition.
    public var word: String
    /// Optional spellings the recogniser tends to produce; each is replaced by `word`.
    public var misheard: [String]
    public init(id: UUID = UUID(), word: String, misheard: [String] = []) {
        self.id = id; self.word = word; self.misheard = misheard
    }
}

public struct Snippet: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var trigger: String
    public var text: String
    public init(id: UUID = UUID(), trigger: String, text: String) {
        self.id = id; self.trigger = trigger; self.text = text
    }
}

/// Everything the refiner needs to know about the situation.
public struct RefineOptions: Sendable {
    public var cleanup: CleanupLevel = .light
    public var style: WritingStyle = .neutral
    public var category: AppCategory = .other
    public var beforeText: String = ""
    public var selectedText: String = ""
    public var afterText: String = ""
    public var userName: String = ""
    public var dictionary: [DictionaryEntry] = []
    public var snippets: [Snippet] = []
    /// Treat "press enter" at the end of a dictation as a command.
    public var enablePressEnterCommand: Bool = false
    /// Skip list building / style rules (AI apps, terminals, "No AI formatting").
    public var plainMode: Bool = false
    public init() {}
}

public struct PreparedText: Sendable {
    public var text: String
    /// Protected spans (snippet expansions, dictionary words) referenced as `[[n]]` in `text`.
    public var tokens: [String]
    public var pressEnter: Bool
}

public struct RefinedText: Sendable, Equatable {
    public var text: String
    public var pressEnter: Bool
}
