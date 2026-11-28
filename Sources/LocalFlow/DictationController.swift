import AppKit
import AVFoundation
import LocalFlowCore

@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()

    enum Phase: Equatable {
        case idle
        case recording(locked: Bool)
        case processing
        case message(String, isError: Bool)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 28)
    @Published private(set) var lastTranscript: String?

    private let settings = SettingsStore.shared
    private let personal = PersonalStore.shared
    private let history = HistoryStore.shared
    private let models = ModelManager.shared
    private let recorder = AudioRecorder()

    private var contextTask: Task<FieldContext, Never>?
    private var recordingStart = Date()
    private var pttDownTime = Date()
    private var lastShortTap: Date?
    private var ignoreNextPttUp = false
    private var pipeline: Task<Void, Never>?
    private var pendingJobs = 0
    private var messageToken = 0

    private init() {
        recorder.onLevel = { [weak self] rms in
            Task { @MainActor in self?.pushLevel(rms) }
        }
        recorder.onFirstBuffer = { [weak self] in
            Task { @MainActor in self?.playStartSound() }
        }
        recorder.onFailure = { [weak self] msg in
            Task { @MainActor in self?.abortRecording(msg) }
        }
        recorder.onLimitReached = { [weak self] in
            Task { @MainActor in self?.stopAndProcess() }
        }
    }

    var isRecording: Bool { if case .recording = phase { return true } else { return false } }

    // MARK: Hotkey events

    func handle(_ event: HotkeyManager.Event) {
        switch event {
        case .pttDown:
            if case .recording(true) = phase { ignoreNextPttUp = true; stopAndProcess(); return }
            guard !isRecording else { return }
            if let t = lastShortTap, Date().timeIntervalSince(t) < 0.45 {
                lastShortTap = nil
                ignoreNextPttUp = true
                startRecording(locked: true)
                return
            }
            pttDownTime = Date()
            startRecording(locked: false)

        case .pttUp:
            if ignoreNextPttUp { ignoreNextPttUp = false; return }
            guard case .recording(false) = phase else { return }
            if Date().timeIntervalSince(pttDownTime) < 0.25 {
                cancelRecording()
                lastShortTap = Date()          // a second quick tap locks hands-free mode
            } else {
                stopAndProcess()
            }

        case .handsFree:
            switch phase {
            case .recording(true):
                // A second press within half a second cancels instead of pasting.
                if Date().timeIntervalSince(recordingStart) < 0.5 { cancelRecording() } else { stopAndProcess() }
            case .recording(false):
                phase = .recording(locked: true)       // Ctrl+Option held, Space pressed: keep going after release
                ignoreNextPttUp = true
            default:
                startRecording(locked: true)
            }

        case .cancel:
            if isRecording { cancelRecording() }

        case .pasteLast:
            Task { await pasteLastTranscript() }
        }
    }

    // MARK: Recording

    private func startRecording(locked: Bool) {
        let permissions = Permissions.shared
        permissions.refresh()
        guard permissions.microphone == .authorized else {
            if permissions.microphone == .notDetermined { permissions.requestMicrophone() }
            flash("Allow microphone access, then try again", isError: true); return
        }
        guard permissions.accessibility else { flash("Grant Accessibility access in LocalFlow > Setup", isError: true); return }
        guard models.isReady(settings.data.whisperModel) else { flash("Download a speech model in LocalFlow > Models", isError: true); return }

        let readText = settings.data.contextAwareness
        contextTask = Task.detached(priority: .userInitiated) { ContextReader.capture(readText: readText) }
        do {
            try recorder.start(deviceUID: settings.data.microphoneUID)
        } catch {
            contextTask?.cancel(); contextTask = nil
            flash(error.localizedDescription, isError: true); return
        }
        levels = Array(repeating: 0, count: levels.count)
        recordingStart = Date()
        phase = .recording(locked: locked)
        preloadModels()
    }

    /// Loads models while the user is still speaking so the load time is hidden.
    private func preloadModels() {
        let s = settings.data
        guard let wdir = models.directory(for: s.whisperModel) else { return }
        let llmDir = (s.useLanguageModel && s.cleanup != .none) ? models.directory(for: s.llmModel) : nil
        Task.detached(priority: .userInitiated) {
            await Transcriber.shared.preload(folder: wdir, idleMinutes: s.whisperIdleMinutes)
        }
        if let llmDir {
            Task.detached(priority: .utility) { await LLMPolisher.shared.preload(dir: llmDir, idleMinutes: s.llmIdleMinutes) }
        }
    }

    private func cancelRecording() {
        _ = recorder.stop()
        contextTask?.cancel(); contextTask = nil
        phase = pendingJobs > 0 ? .processing : .idle
    }

    private func abortRecording(_ message: String) {
        guard isRecording else { return }
        let samples = recorder.stop()
        contextTask?.cancel(); contextTask = nil
        // Keep what was captured so far if there is a meaningful amount of it.
        if samples.count > 16_000 { flash(message + " Processing what was recorded.", isError: true); enqueue(samples: samples, context: nil) }
        else { flash(message, isError: true) }
    }

    func stopAndProcess() {
        guard isRecording else { return }
        let samples = recorder.stop()
        if settings.data.playSounds { NSSound(named: "Pop")?.play() }
        let ctx = contextTask
        contextTask = nil
        enqueue(samples: samples, context: ctx)
    }

    private func enqueue(samples: [Float], context: Task<FieldContext, Never>?) {
        pendingJobs += 1
        phase = .processing
        let previous = pipeline
        pipeline = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let ctx = await context?.value
            await self.runJob(samples: samples, context: ctx)
            self.pendingJobs -= 1
            if self.pendingJobs == 0, case .processing = self.phase { self.phase = .idle }
        }
    }

    // MARK: Processing

    private func runJob(samples: [Float], context: FieldContext?) async {
        let s = settings.data
        let analysis = AudioAnalysis.analyze(samples)
        guard analysis.hasSpeech else { flash("Didn't catch that", isError: false); return }
        guard let whisperDir = models.directory(for: s.whisperModel) else {
            flash("Download a speech model in LocalFlow > Models", isError: true); return
        }

        // Keep the recording for Retry if the user allows it.
        var audioFile: String?
        if s.audioRetention != .never, s.historyRetention != .never {
            let name = UUID().uuidString + ".wav"
            if (try? AudioFileIO.write(analysis.samples, to: AppPaths.audio.appendingPathComponent(name))) != nil { audioFile = name }
        }

        let started = Date()
        let raw: String
        do {
            raw = try await Transcriber.shared.transcribe(
                samples: analysis.samples, folder: whisperDir, language: s.language,
                multilingual: ModelCatalog.whisperInfo(s.whisperModel)?.multilingual ?? false,
                biasWords: personal.biasWords, idleMinutes: s.whisperIdleMinutes)
        } catch {
            appLog.error("Transcription failed: \(error.localizedDescription)")
            flash("Transcription failed: \(error.localizedDescription)", isError: true)
            // Keep the audio and a history row so the user can retry.
            if let f = audioFile {
                history.add(HistoryEntry(raw: "", text: "", appName: context?.appName ?? "", category: context?.category ?? .other,
                                         duration: analysis.trimmedDuration, audioFile: f))
            }
            return
        }
        guard !raw.isEmpty else {
            if let f = audioFile { try? FileManager.default.removeItem(at: AppPaths.audio.appendingPathComponent(f)) }
            flash("Didn't catch that", isError: false); return
        }
        let asrTime = Date().timeIntervalSince(started)

        let options = refineOptions(context: context)
        let final = await refine(raw: raw, options: options)
        let totalTime = Date().timeIntervalSince(started)
        appLog.info("dictation: audio \(analysis.trimmedDuration, format: .fixed(precision: 1))s, asr \(asrTime, format: .fixed(precision: 2))s, total \(totalTime, format: .fixed(precision: 2))s")

        await TextInserter.insert(final.text, pressEnter: final.pressEnter, keepOnClipboard: s.alsoCopyToClipboard)
        lastTranscript = final.text
        history.add(HistoryEntry(raw: raw, text: final.text.trimmingCharacters(in: .whitespaces), appName: context?.appName ?? "",
                                 category: options.category, duration: analysis.trimmedDuration, audioFile: audioFile))
        history.prune()
    }

    /// Rules first, then (optionally) the local language model, then rules again. Always falls back to the rules-only result.
    private func refine(raw: String, options: RefineOptions) async -> RefinedText {
        let s = settings.data
        let prepared = TextRefiner.prepare(raw, options: options)
        var text = prepared.text
        if s.useLanguageModel, TextRefiner.shouldPolish(text, options: options), let dir = models.directory(for: s.llmModel) {
            let prompt = PolishPrompt.build(text: text, options: options)
            do {
                let out = try await LLMPolisher.shared.polish(
                    system: prompt.system, user: prompt.user, maxTokens: PolishPrompt.maxTokens(for: text),
                    dir: dir, idleMinutes: s.llmIdleMinutes)
                if let valid = OutputValidator.validate(input: text, output: out, level: options.cleanup, tokenCount: prepared.tokens.count) {
                    text = valid
                } else {
                    appLog.info("LLM output rejected by validator; using rule-based result")
                }
            } catch {
                appLog.error("LLM polish failed: \(error.localizedDescription)")
            }
        }
        return TextRefiner.finalize(text, prepared: prepared, options: options)
    }

    private func refineOptions(context: FieldContext?) -> RefineOptions {
        let s = settings.data
        var o = RefineOptions()
        let category = context?.category ?? .other
        o.cleanup = s.cleanup
        o.category = category
        o.style = s.style(for: category)
        o.beforeText = context?.before ?? ""
        o.selectedText = context?.selected ?? ""
        o.afterText = context?.after ?? ""
        o.userName = s.userName
        o.dictionary = personal.data.dictionary
        o.snippets = personal.data.snippets
        o.enablePressEnterCommand = s.pressEnterCommand
        o.plainMode = category == .ai || (context?.isTerminal ?? false)
        return o
    }

    // MARK: History actions

    /// Re-runs transcription on a stored recording. Returns the new text (not inserted anywhere).
    func retry(_ entry: HistoryEntry) async -> String? {
        let s = settings.data
        guard let file = entry.audioFile, let dir = models.directory(for: s.whisperModel) else { return nil }
        guard !isRecording, pendingJobs == 0 else { flash("Finish the current dictation first", isError: false); return nil }
        do {
            let samples = try AudioFileIO.read(AppPaths.audio.appendingPathComponent(file))
            let raw = try await Transcriber.shared.transcribe(
                samples: samples, folder: dir, language: s.language,
                multilingual: ModelCatalog.whisperInfo(s.whisperModel)?.multilingual ?? false,
                biasWords: personal.biasWords, idleMinutes: s.whisperIdleMinutes)
            guard !raw.isEmpty else { return nil }
            var options = refineOptions(context: nil)
            options.category = entry.category
            options.style = s.style(for: entry.category)
            let final = await refine(raw: raw, options: options)
            var updated = entry
            updated.raw = raw
            updated.text = final.text.trimmingCharacters(in: .whitespaces)
            history.update(updated)
            return updated.text
        } catch {
            flash("Retry failed: \(error.localizedDescription)", isError: true)
            return nil
        }
    }

    func pasteLastTranscript() async {
        guard let t = lastTranscript ?? history.entries.first?.text, !t.isEmpty else { flash("Nothing to paste yet", isError: false); return }
        await TextInserter.insert(t, pressEnter: false, keepOnClipboard: settings.data.alsoCopyToClipboard)
    }

    // MARK: UI state

    private func pushLevel(_ rms: Float) {
        guard isRecording else { return }
        let scaled = min(1, rms * 9)
        levels.removeFirst()
        levels.append(scaled)
    }

    private func playStartSound() {
        if settings.data.playSounds, isRecording { NSSound(named: "Tink")?.play() }
    }

    func flash(_ text: String, isError: Bool) {
        messageToken += 1
        let token = messageToken
        phase = .message(text, isError: isError)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: isError ? 3_500_000_000 : 1_800_000_000)
            guard let self, self.messageToken == token, case .message = self.phase else { return }
            self.phase = self.pendingJobs > 0 ? .processing : .idle
        }
    }
}
