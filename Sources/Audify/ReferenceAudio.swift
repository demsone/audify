import AVFoundation
import Foundation

enum ReferenceGrade: String, Codable, Hashable {
    case good = "Good reference"
    case usable = "Usable reference"
    case needsBetter = "Needs a better reference"
}

/// What Audify measured about a voice reference recording, in plain language.
struct ReferenceAnalysis: Codable, Hashable {
    var duration: Double
    var speechSeconds: Double
    var peak: Float
    var clippedFraction: Double
    var noiseFloor: Float
    var issues: [String]
    var grade: ReferenceGrade
}

enum ReferenceAudio {
    /// The cloning model listens to roughly the first 10 seconds of a reference, so Audify keeps the best 12.
    static let windowLength: Double = 12
    static let frameLength: Double = 0.05

    struct Mono {
        var samples: [Float]
        var sampleRate: Double
        var duration: Double { sampleRate > 0 ? Double(samples.count) / sampleRate : 0 }
    }

    static func loadMono(_ url: URL) throws -> Mono {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AudifyError.noAudio
        }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else { throw AudifyError.noAudio }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: frames)
        for channel in 0..<channelCount {
            let pointer = channels[channel]
            for frame in 0..<frames { mono[frame] += pointer[frame] }
        }
        if channelCount > 1 {
            let scale = 1 / Float(channelCount)
            for frame in 0..<frames { mono[frame] *= scale }
        }
        return Mono(samples: mono, sampleRate: format.sampleRate)
    }

    static func frameLevels(_ samples: [Float], sampleRate: Double) -> [Float] {
        let size = max(1, Int(sampleRate * frameLength))
        var levels: [Float] = []
        levels.reserveCapacity(samples.count / size + 1)
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + size)
            var sum: Float = 0
            for sample in index..<end { sum += samples[sample] * samples[sample] }
            levels.append((sum / Float(end - index)).squareRoot())
            index = end
        }
        return levels
    }

    static func analyze(_ samples: [Float], sampleRate: Double) -> ReferenceAnalysis {
        let duration = sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        let levels = frameLevels(samples, sampleRate: sampleRate)
        let loudest = levels.max() ?? 0
        let threshold = max(0.008, loudest * 0.12)
        let speechSeconds = Double(levels.filter { $0 > threshold }.count) * frameLength
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let clipped = samples.isEmpty ? 0 : Double(samples.filter { abs($0) >= 0.99 }.count) / Double(samples.count)
        let sorted = levels.sorted()
        let noiseFloor = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, sorted.count / 10)]

        var issues: [String] = []
        var grade = ReferenceGrade.good
        func flag(_ message: String, _ level: ReferenceGrade) {
            issues.append(message)
            if level == .needsBetter { grade = .needsBetter } else if grade == .good { grade = .usable }
        }
        if duration < 5 {
            flag("Too short. Record at least 10 seconds of natural speech.", .needsBetter)
        } else if speechSeconds < 5 {
            flag("Not enough talking. Audify heard about \(Int(speechSeconds.rounded())) seconds of speech; aim for 10 or more.", .needsBetter)
        } else if speechSeconds < 8 {
            flag("A little short. 10 to 20 seconds of speech gives a closer match.", .usable)
        }
        if peak < 0.05 {
            flag("Very quiet. Move closer to the microphone or raise the input level.", .needsBetter)
        } else if peak < 0.15 {
            flag("A bit quiet. A slightly louder recording will clone more cleanly.", .usable)
        }
        if clipped > 0.001 {
            flag("Distorted. Parts of the recording are too loud; lower the input level and record again.", .needsBetter)
        }
        if loudest > 0, noiseFloor > 0.015, noiseFloor / loudest > 0.15 {
            flag("Background noise is noticeable. A quieter room will sound cleaner.", .usable)
        }
        return ReferenceAnalysis(duration: duration, speechSeconds: speechSeconds, peak: peak, clippedFraction: clipped,
                                 noiseFloor: noiseFloor, issues: issues, grade: grade)
    }

    /// Start time of the window with the most speech in it.
    static func bestWindowStart(_ samples: [Float], sampleRate: Double, length: Double = windowLength) -> Double {
        let duration = sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        guard duration > length else { return 0 }
        let levels = frameLevels(samples, sampleRate: sampleRate)
        let loudest = levels.max() ?? 0
        let threshold = max(0.008, loudest * 0.12)
        let window = Int(length / frameLength)
        guard levels.count > window else { return 0 }
        var speech = levels.prefix(window).filter { $0 > threshold }.count
        var best = speech
        var bestIndex = 0
        for start in 1...(levels.count - window) {
            if levels[start - 1] > threshold { speech -= 1 }
            if levels[start + window - 1] > threshold { speech += 1 }
            if speech > best { best = speech; bestIndex = start }
        }
        return Double(bestIndex) * frameLength
    }

    static func slice(_ mono: Mono, start: Double, length: Double) -> [Float] {
        let first = max(0, min(mono.samples.count, Int(start * mono.sampleRate)))
        let last = max(first, min(mono.samples.count, first + Int(length * mono.sampleRate)))
        var clip = Array(mono.samples[first..<last])
        let fade = min(clip.count / 2, Int(0.02 * mono.sampleRate))
        if fade > 0 {
            for index in 0..<fade {
                let gain = Float(index) / Float(fade)
                clip[index] *= gain
                clip[clip.count - 1 - index] *= gain
            }
        }
        return clip
    }

    static func writeWAV(_ samples: [Float], sampleRate: Double, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(max(1, samples.count))),
              let channel = buffer.floatChannelData?[0] else { throw AudifyError.noAudio }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        try file.write(from: buffer)
    }

    /// Copies the original recording into the voice's folder and writes the trimmed reference the model uses.
    static func prepare(source: URL, windowStart: Double?, voiceFolder: URL) throws -> (original: URL, reference: URL, analysis: ReferenceAnalysis, windowStart: Double) {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: voiceFolder, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "wav" : source.pathExtension.lowercased()
        let original = voiceFolder.appendingPathComponent("original.\(ext)")
        if source.standardizedFileURL != original.standardizedFileURL {
            try? fileManager.removeItem(at: original)
            try fileManager.copyItem(at: source, to: original)
        }
        let mono = try loadMono(original)
        let start = windowStart ?? bestWindowStart(mono.samples, sampleRate: mono.sampleRate)
        let clip = slice(mono, start: start, length: windowLength)
        let reference = voiceFolder.appendingPathComponent("reference.wav")
        try writeWAV(clip, sampleRate: mono.sampleRate, to: reference)
        var analysis = analyze(clip, sampleRate: mono.sampleRate)
        analysis.duration = mono.duration > windowLength ? min(windowLength, mono.duration - start) : mono.duration
        return (original, reference, analysis, start)
    }
}

/// Records a reference straight from the Mac's microphone.
@MainActor
final class VoiceRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published private(set) var isRecording = false
    @Published private(set) var level: Float = 0
    @Published private(set) var elapsed: Double = 0
    @Published var permissionDenied = false

    static let maximumDuration: Double = 60
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private(set) var lastRecording: URL?

    func start() async throws {
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .audio)
        default: granted = false
        }
        guard granted else { permissionDenied = true; return }
        permissionDenied = false
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audify-recording-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        recorder.isMeteringEnabled = true
        guard recorder.record(forDuration: Self.maximumDuration) else { throw AudifyError.recordingFailed }
        self.recorder = recorder
        lastRecording = url
        isRecording = true
        elapsed = 0
        startMeterTimer()
    }

    private func startMeterTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.05, target: self, selector: #selector(tickTimer), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @discardableResult
    func stop() -> URL? {
        recorder?.stop()
        finish()
        return lastRecording
    }

    @objc private func tickTimer() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0)
        level = max(0, min(1, (power + 55) / 55))
        elapsed = recorder.currentTime
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        isRecording = false
        level = 0
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in self.finish() }
    }
}
