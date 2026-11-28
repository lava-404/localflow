import Foundation
import MLX
import MLXLLM
import MLXLMCommon

/// Local language model (MLX, 4-bit) used for grammar and clarity edits.
/// Loaded on demand, released after a period of inactivity, deterministic (temperature 0).
actor LLMPolisher {
    static let shared = LLMPolisher()

    private var container: ModelContainer?
    private var loadedDir: String?
    private var lastUse = Date()
    private var idleTask: Task<Void, Never>?
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []

    private func ensureLoaded(dir: URL) async throws -> ModelContainer {
        if let container, loadedDir == dir.path { return container }
        container = nil
        // Keep MLX's buffer cache small: this model is tiny and we want memory returned to the system.
        MLX.GPU.set(cacheLimit: 32 * 1024 * 1024)
        let c = try await LLMModelFactory.shared.loadContainer(configuration: ModelConfiguration(directory: dir))
        container = c
        loadedDir = dir.path
        return c
    }

    func preload(dir: URL, idleMinutes: Int) async {
        do { _ = try await ensureLoaded(dir: dir) } catch { appLog.error("LLM preload failed: \(error.localizedDescription)") }
        touch(idleMinutes: idleMinutes)
    }

    /// Returns the model's raw output. The caller validates it before use.
    func polish(system: String, user: String, maxTokens: Int, dir: URL, idleMinutes: Int, deadline: TimeInterval = 4.0) async throws -> String {
        let key = system + "\u{1}" + user
        if let hit = cache[key] { return hit }
        let c = try await ensureLoaded(dir: dir)
        let started = Date()
        let output: String = try await c.perform { context in
            let input = try await context.processor.prepare(
                input: UserInput(messages: [["role": "system", "content": system], ["role": "user", "content": user]]))
            let result = try MLXLMCommon.generate(
                input: input, parameters: GenerateParameters(temperature: 0), context: context
            ) { tokens in
                (tokens.count >= maxTokens || Date().timeIntervalSince(started) > deadline) ? .stop : .more
            }
            return result.output
        }
        touch(idleMinutes: idleMinutes)
        cache[key] = output
        cacheOrder.append(key)
        if cacheOrder.count > 24 { cache.removeValue(forKey: cacheOrder.removeFirst()) }
        return output
    }

    private func touch(idleMinutes: Int) {
        lastUse = Date()
        idleTask?.cancel()
        let seconds = Double(max(1, idleMinutes)) * 60
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdle(after: seconds)
        }
    }

    private func unloadIfIdle(after seconds: Double) async {
        guard Date().timeIntervalSince(lastUse) >= seconds - 1 else { return }
        unload()
    }

    func unload() {
        idleTask?.cancel()
        idleTask = nil
        container = nil
        loadedDir = nil
        MLX.GPU.clearCache()
    }
}
