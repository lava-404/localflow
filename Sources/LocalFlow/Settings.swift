import Foundation
import LocalFlowCore
import ServiceManagement

enum HistoryRetention: String, Codable, CaseIterable, Identifiable {
    case keep, day, never
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keep: return "Keep until I delete"
        case .day: return "Delete after 24 hours"
        case .never: return "Don't save history"
        }
    }
}

enum AudioRetention: String, Codable, CaseIterable, Identifiable {
    case never, day, twoWeeks
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return "Never keep recordings"
        case .day: return "Keep for 24 hours (enables Retry)"
        case .twoWeeks: return "Keep for 14 days (enables Retry)"
        }
    }
    var maxAge: TimeInterval? {
        switch self {
        case .never: return 0
        case .day: return 86_400
        case .twoWeeks: return 14 * 86_400
        }
    }
}

struct SettingsData: Codable, Equatable {
    var pushToTalk: Shortcut = .controlOption
    var handsFree: Shortcut = .controlOptionSpace
    var pasteLast: Shortcut = .controlCommandV

    var microphoneUID: String? = nil
    var whisperModel: String = ModelCatalog.defaultWhisper
    var llmModel: String = ModelCatalog.defaultLLM
    var language: String = "en"

    var cleanup: CleanupLevel = .light
    var useLanguageModel: Bool = true
    var styles: [String: WritingStyle] = [:]
    var userName: String = ""
    var contextAwareness: Bool = true
    var pressEnterCommand: Bool = false

    var playSounds: Bool = true
    var showBarWhenIdle: Bool = false
    var alsoCopyToClipboard: Bool = false

    var historyRetention: HistoryRetention = .keep
    var audioRetention: AudioRetention = .day
    var whisperIdleMinutes: Int = 10
    var llmIdleMinutes: Int = 5
    var onboardingDone: Bool = false

    func style(for category: AppCategory) -> WritingStyle { styles[category.rawValue] ?? .neutral }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var data: SettingsData {
        didSet { if data != oldValue { JSONStore.save(data, to: AppPaths.settingsFile) } }
    }

    private init() {
        data = JSONStore.load(SettingsData.self, from: AppPaths.settingsFile) ?? SettingsData()
    }

    // Launch at login is owned by the system, so it is read live rather than stored.
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                appLog.error("Launch at login failed: \(error.localizedDescription)")
            }
            objectWillChange.send()
        }
    }
}
