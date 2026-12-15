import AppKit
import AVFoundation
import Foundation

@MainActor
final class AudioPlaybackController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var isLooping = false
    @Published private(set) var currentTime = 0.0

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var selection = SelectionRange()

    func load(_ url: URL) throws {
        stop()
        player = try AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        player?.prepareToPlay()
        currentTime = 0
    }

    func playPause(url: URL, selection: SelectionRange? = nil) throws {
        if player == nil || player?.url != url {
            let resume = currentTime
            try load(url)
            if let player, resume > 0, resume < player.duration { player.currentTime = resume; currentTime = resume }
        }
        if isPlaying { pause(); return }
        if let selection, selection.isValid { self.selection = selection; player?.currentTime = selection.start }
        else {
            self.selection = SelectionRange(start: 0, end: player?.duration ?? 0)
            if let player, player.currentTime >= player.duration - 0.01 { player.currentTime = 0 }
        }
        isLooping = false
        startPlayback()
    }

    /// Moves the playhead without starting playback.
    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, player?.duration ?? seconds))
        player?.currentTime = clamped
        currentTime = clamped
        if isPlaying && isLooping == false && selection.isValid && clamped >= selection.end {
            selection = SelectionRange(start: 0, end: player?.duration ?? 0)
        }
    }

    /// Forgets the loaded file (after a re-render) but keeps the playhead position.
    func unload() {
        let position = currentTime
        stop()
        player = nil
        currentTime = position
    }

    func playSelection(url: URL, selection: SelectionRange, loop: Bool) throws {
        guard selection.isValid else { throw AudifyError.noSelection }
        if player == nil || player?.url != url { try load(url) }
        self.selection = selection
        isLooping = loop
        player?.currentTime = selection.start
        startPlayback()
    }

    func pause() {
        player?.pause()
        timer?.invalidate()
        isPlaying = false
    }

    func stop() {
        player?.stop()
        timer?.invalidate()
        isPlaying = false
        isLooping = false
        currentTime = 0
    }

    private func startPlayback() {
        player?.play()
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: 0.025, target: self, selector: #selector(tickTimer), userInfo: nil, repeats: true)
    }

    @objc private func tickTimer() { tick() }

    private func tick() {
        guard let player else { return }
        currentTime = player.currentTime
        if selection.isValid, player.currentTime >= selection.end {
            if isLooping {
                player.currentTime = selection.start
                player.play()
            } else {
                pause()
                player.currentTime = selection.start
                currentTime = selection.start
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.timer?.invalidate()
            self.isPlaying = false
            self.isLooping = false
        }
    }
}

enum AudioInspector {
    static func duration(of url: URL) -> Double {
        (try? AVAudioPlayer(contentsOf: url).duration) ?? 0
    }

    static func waveform(url: URL, targetSamples: Int = 700) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { return [] }
        do { try file.read(into: buffer) } catch { return [] }
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return [] }
        let total = Int(buffer.frameLength)
        let stride = max(1, total / targetSamples)
        var values: [Float] = []
        values.reserveCapacity(targetSamples)
        var index = 0
        while index < total {
            let end = min(total, index + stride)
            var peak: Float = 0
            for sample in index..<end { peak = max(peak, abs(channels[0][sample])) }
            values.append(peak)
            index = end
        }
        let ceiling = values.max() ?? 1
        return ceiling > 0 ? values.map { $0 / ceiling } : values
    }
}

@MainActor
final class SystemVoiceGenerator: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var file: AVAudioFile?
    private var continuation: CheckedContinuation<Void, Error>?
    private var settleTask: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func generate(text: String, voiceIdentifier: String?, rate: Float, destination: URL) async throws {
        try? FileManager.default.removeItem(at: destination)
        file = nil
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? AVSpeechSynthesisVoice(language: "en-AU")
        utterance.rate = min(0.62, max(0.32, 0.5 * rate))
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            synthesizer.write(utterance) { [weak self] buffer in
                guard let self, let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    Task { @MainActor in self.finishGeneration() }
                    return
                }
                do {
                    if self.file == nil {
                        self.file = try AVAudioFile(forWriting: destination, settings: pcm.format.settings)
                    }
                    try self.file?.write(from: pcm)
                    Task { @MainActor in self.scheduleSettledCompletion() }
                } catch {
                    Task { @MainActor in
                        self.finishGeneration(error: error)
                    }
                }
            }
        }
    }

    private func scheduleSettledCompletion() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.finishGeneration()
        }
    }

    private func finishGeneration(error: Error? = nil) {
        settleTask?.cancel()
        settleTask = nil
        file = nil
        guard let continuation else { return }
        self.continuation = nil
        if let error { continuation.resume(throwing: error) }
        else { continuation.resume() }
    }
}

enum AudioExporter {
    static func exportPCM(source: URL, destination: URL, selection: SelectionRange?, operations: [EditOperation]) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let sampleRate = format.sampleRate
        let startFrame = AVAudioFramePosition((selection?.start ?? 0) * sampleRate)
        let requestedEnd = AVAudioFramePosition((selection?.end ?? Double(input.length) / sampleRate) * sampleRate)
        let endFrame = min(input.length, max(startFrame, requestedEnd))
        let frameCount = AVAudioFrameCount(max(0, endFrame - startFrame))
        guard frameCount > 0 else { throw AudifyError.noSelection }
        input.framePosition = startFrame
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { throw AudifyError.noAudio }
        try input.read(into: buffer, frameCount: frameCount)
        apply(operations: operations, to: buffer, absoluteStart: Double(startFrame) / sampleRate)
        try? FileManager.default.removeItem(at: destination)
        let output = try AVAudioFile(forWriting: destination, settings: format.settings)
        try output.write(from: buffer)
    }

    private static func apply(operations: [EditOperation], to buffer: AVAudioPCMBuffer, absoluteStart: Double) {
        guard let channels = buffer.floatChannelData else { return }
        let sampleRate = buffer.format.sampleRate
        let channelCount = Int(buffer.format.channelCount)
        for operation in operations {
            let localStart = max(0, Int((operation.start - absoluteStart) * sampleRate))
            let localEnd = min(Int(buffer.frameLength), Int((operation.end - absoluteStart) * sampleRate))
            guard localEnd > localStart else { continue }
            for channel in 0..<channelCount {
                for frame in localStart..<localEnd {
                    switch operation.kind {
                    case .silence, .cut, .delete:
                        channels[channel][frame] = 0
                    case .gain:
                        channels[channel][frame] *= Float(operation.amount)
                    case .fadeIn:
                        channels[channel][frame] *= Float(frame - localStart) / Float(max(1, localEnd - localStart))
                    case .fadeOut:
                        channels[channel][frame] *= 1 - Float(frame - localStart) / Float(max(1, localEnd - localStart))
                    case .normalize:
                        break
                    default:
                        break
                    }
                }
            }
        }
    }
}
