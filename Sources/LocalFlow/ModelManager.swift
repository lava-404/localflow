import Foundation
import Hub
import MLXLMCommon
import LocalFlowCore

enum ModelStatus: Equatable {
    case notInstalled
    case downloading(Double)
    case installing
    case ready
    case failed(String)
}

/// Tracks which models are on disk, downloads them, and resolves their folders.
@MainActor
final class ModelManager: ObservableObject {
    static let shared = ModelManager()

    @Published private(set) var status: [String: ModelStatus] = [:]
    private var manifest: [String: String]   // model id -> absolute folder path

    private init() {
        manifest = JSONStore.load([String: String].self, from: AppPaths.modelManifest) ?? [:]
        for (id, path) in manifest where !FileManager.default.fileExists(atPath: path) { manifest[id] = nil }
        for id in ModelCatalog.whisper.map(\.id) + ModelCatalog.llm.map(\.id) {
            status[id] = manifest[id] != nil ? .ready : .notInstalled
        }
    }

    func directory(for id: String) -> URL? {
        guard let p = manifest[id], FileManager.default.fileExists(atPath: p) else { return nil }
        return URL(fileURLWithPath: p)
    }

    func isReady(_ id: String) -> Bool { directory(for: id) != nil }

    private func record(_ id: String, folder: URL) {
        manifest[id] = folder.path
        JSONStore.save(manifest, to: AppPaths.modelManifest)
        status[id] = .ready
    }

    private func setProgress(_ id: String, _ fraction: Double) {
        if case .downloading = status[id] ?? .notInstalled { status[id] = .downloading(min(1, max(0, fraction))) }
    }

    private func isBusy(_ id: String) -> Bool {
        switch status[id] ?? .notInstalled {
        case .downloading, .installing: return true
        default: return false
        }
    }

    func installWhisper(_ id: String) {
        guard !isBusy(id) else { return }
        start { await self.runInstallWhisper(id) }
    }

    func installLLM(_ id: String) {
        guard !isBusy(id) else { return }
        start { await self.runInstallLLM(id) }
    }

    private func start(_ work: @escaping () async -> Void) { Task { await work() } }

    private func runInstallWhisper(_ id: String) async {
        status[id] = .downloading(0)
        do {
            let folder = try await WhisperKitDownloader.download(variant: id, base: AppPaths.whisperModels) { [weak self] f in
                Task { @MainActor in self?.setProgress(id, f) }
            }
            status[id] = .installing
            try await Transcriber.shared.install(folder: folder)
            record(id, folder: folder)
        } catch {
            appLog.error("Whisper install failed: \(error.localizedDescription)")
            status[id] = .failed(Self.describe(error))
        }
    }

    private func runInstallLLM(_ id: String) async {
        status[id] = .downloading(0)
        do {
            let hub = HubApi(downloadBase: AppPaths.llmModels)
            let folder = try await downloadModel(hub: hub, configuration: ModelConfiguration(id: id)) { [weak self] progress in
                let f = progress.fractionCompleted
                Task { @MainActor in self?.setProgress(id, f) }
            }
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("config.json").path) else {
                throw NSError(domain: "LocalFlow", code: 1, userInfo: [NSLocalizedDescriptionKey: "The download finished but the model files are incomplete."])
            }
            record(id, folder: folder)
        } catch {
            appLog.error("LLM install failed: \(error.localizedDescription)")
            status[id] = .failed(Self.describe(error))
        }
    }

    func remove(_ id: String) {
        if let p = manifest[id] { try? FileManager.default.removeItem(atPath: p) }
        manifest[id] = nil
        JSONStore.save(manifest, to: AppPaths.modelManifest)
        status[id] = .notInstalled
        Task {
            if ModelCatalog.whisper.contains(where: { $0.id == id }) { await Transcriber.shared.unload() } else { await LLMPolisher.shared.unload() }
        }
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return "Network problem: \(ns.localizedDescription). Check your connection and try again." }
        return error.localizedDescription
    }
}
