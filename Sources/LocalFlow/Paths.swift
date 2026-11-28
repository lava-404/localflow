import Foundation
import os

enum AppPaths {
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("LocalFlow", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static func dir(_ name: String) -> URL {
        let u = support.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var whisperModels: URL { dir("Models/whisper") }
    static var whisperTokenizers: URL { dir("Models/tokenizers") }
    static var llmModels: URL { dir("Models/llm") }
    static var audio: URL { dir("Audio") }
    static var settingsFile: URL { support.appendingPathComponent("settings.json") }
    static var personalFile: URL { support.appendingPathComponent("personalization.json") }
    static var historyFile: URL { support.appendingPathComponent("history.json") }
    static var modelManifest: URL { support.appendingPathComponent("models.json") }
}

let appLog = Logger(subsystem: "dev.localflow.app", category: "app")

enum JSONStore {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    static func save<T: Encodable>(_ value: T, to url: URL) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        do {
            let data = try enc.encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            appLog.error("Failed to save \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
