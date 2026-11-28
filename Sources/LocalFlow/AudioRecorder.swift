import AVFoundation
import AudioToolbox

enum RecorderError: LocalizedError {
    case noInput, formatUnavailable, startFailed(String)
    var errorDescription: String? {
        switch self {
        case .noInput: return "No microphone is available."
        case .formatUnavailable: return "The microphone format is not supported."
        case .startFailed(let m): return "Could not start recording: \(m)"
        }
    }
}

/// Captures microphone audio as 16 kHz mono Float32 (what Whisper expects).
/// The audio engine only runs while a dictation is active, so nothing is captured or running when idle.
final class AudioRecorder: @unchecked Sendable {
    static let maxSeconds = 20 * 60

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private var gotFirstBuffer = false
    private var running = false
    private var configObserver: NSObjectProtocol?

    var onLevel: (@Sendable (Float) -> Void)?
    var onFirstBuffer: (@Sendable () -> Void)?
    var onFailure: (@Sendable (String) -> Void)?
    var onLimitReached: (@Sendable () -> Void)?

    func start(deviceUID: String?) throws {
        guard !running else { return }
        lock.lock(); samples.removeAll(keepingCapacity: true); samples.reserveCapacity(16_000 * 30); gotFirstBuffer = false; lock.unlock()

        let input = engine.inputNode
        if let uid = deviceUID, let dev = AudioDevices.deviceID(forUID: uid), let unit = input.audioUnit {
            var id = dev
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noInput }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: format, to: target) else { throw RecorderError.formatUnavailable }
        converter = conv

        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.process(buffer, target: target)
        }
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self, self.running else { return }
            self.onFailure?("The microphone changed or was disconnected.")
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw RecorderError.startFailed(error.localizedDescription)
        }
        running = true
    }

    private func process(_ buffer: AVAudioPCMBuffer, target: AVAudioFormat) {
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        _ = converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let ptr = out.floatChannelData?[0] else { return }
        let n = Int(out.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += ptr[i] * ptr[i] }
        let rms = (sum / Float(n)).squareRoot()

        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: ptr, count: n))
        let first = !gotFirstBuffer
        gotFirstBuffer = true
        let atLimit = samples.count >= AudioRecorder.maxSeconds * 16_000
        lock.unlock()

        if first { onFirstBuffer?() }
        onLevel?(rms)
        if atLimit { onLimitReached?() }
    }

    /// Stops capture and returns everything recorded.
    @discardableResult
    func stop() -> [Float] {
        if running {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
        }
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        converter = nil
        lock.lock()
        let out = samples
        samples = []
        lock.unlock()
        return out
    }
}

/// Reads and writes 16 kHz mono WAV files (used for "Retry" from history).
enum AudioFileIO {
    static func write(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { buf.floatChannelData![0].update(from: base, count: samples.count) }
        }
        try file.write(from: buf)
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: buf)
        guard let ptr = buf.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: ptr, count: Int(buf.frameLength)))
    }
}
