import Foundation
import LocalFlowCore

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var raw: String
    var text: String            // what was inserted
    var appName: String
    var category: AppCategory
    var duration: Double
    var audioFile: String?      // file name inside AppPaths.audio
    var wordCount: Int { text.split { $0.isWhitespace }.count }
}

@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var entries: [HistoryEntry] = []
    private var saveTask: Task<Void, Never>?

    private init() {
        entries = JSONStore.load([HistoryEntry].self, from: AppPaths.historyFile) ?? []
        prune()
    }

    var totalWords: Int { entries.reduce(0) { $0 + $1.wordCount } }

    func add(_ e: HistoryEntry) {
        let retention = SettingsStore.shared.data.historyRetention
        guard retention != .never else {
            if let f = e.audioFile { try? FileManager.default.removeItem(at: AppPaths.audio.appendingPathComponent(f)) }
            return
        }
        entries.insert(e, at: 0)
        if entries.count > 500 { removeAudio(for: Array(entries[500...])); entries = Array(entries.prefix(500)) }
        scheduleSave()
    }

    func update(_ e: HistoryEntry) {
        if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = e; scheduleSave() }
    }

    func delete(_ e: HistoryEntry) {
        removeAudio(for: [e])
        entries.removeAll { $0.id == e.id }
        scheduleSave()
    }

    func clear() {
        removeAudio(for: entries)
        entries = []
        scheduleSave()
    }

    /// Applies retention rules to text history and recorded audio.
    func prune() {
        let s = SettingsStore.shared.data
        if s.historyRetention == .day {
            let cutoff = Date().addingTimeInterval(-86_400)
            let old = entries.filter { $0.date < cutoff }
            removeAudio(for: old)
            entries.removeAll { $0.date < cutoff }
        }
        if let maxAge = s.audioRetention.maxAge {
            let cutoff = Date().addingTimeInterval(-maxAge)
            for i in entries.indices where entries[i].date < cutoff || maxAge == 0 {
                if let f = entries[i].audioFile {
                    try? FileManager.default.removeItem(at: AppPaths.audio.appendingPathComponent(f))
                    entries[i].audioFile = nil
                }
            }
        }
        // Orphaned files.
        let referenced = Set(entries.compactMap(\.audioFile))
        if let files = try? FileManager.default.contentsOfDirectory(atPath: AppPaths.audio.path) {
            for f in files where !referenced.contains(f) { try? FileManager.default.removeItem(at: AppPaths.audio.appendingPathComponent(f)) }
        }
        scheduleSave()
    }

    private func removeAudio(for list: [HistoryEntry]) {
        for e in list { if let f = e.audioFile { try? FileManager.default.removeItem(at: AppPaths.audio.appendingPathComponent(f)) } }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            JSONStore.save(self.entries, to: AppPaths.historyFile)
        }
    }
}
