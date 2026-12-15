import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable, Codable {
    case wav = "WAV"
    case aiff = "AIFF"
    case m4a = "M4A (AAC)"
    case mp3 = "MP3"

    var id: String { rawValue }
    var fileExtension: String {
        switch self {
        case .wav: "wav"
        case .aiff: "aiff"
        case .m4a: "m4a"
        case .mp3: "mp3"
        }
    }
    var contentType: UTType {
        switch self {
        case .wav: .wav
        case .aiff: .aiff
        case .m4a: .mpeg4Audio
        case .mp3: .mp3
        }
    }
    var isLossless: Bool { self == .wav || self == .aiff }
}

struct ExportRequest: Identifiable {
    var id = UUID()
    var selection: SelectionRange?
}

struct ExportOptions: Codable, Equatable {
    var format: ExportFormat = .wav
    /// nil keeps the audio's own sample rate.
    var sampleRate: Double?
    var bitDepth = 24
    /// nil keeps the audio's own channel layout.
    var channels: Int?
    /// Integrated loudness target in LUFS, or nil to leave the level alone.
    var loudness: Double?
    var bitRate = 256
    var template = "{project} - {item} - {part}"
    var includeCredits = true

    private static let defaultsKey = "AudifyExportOptions"

    static func load() -> ExportOptions {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let options = try? JSONDecoder().decode(ExportOptions.self, from: data) else { return ExportOptions() }
        return options
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }

    func fileName(project: String, item: String, isSelection: Bool, date: Date = Date()) -> String {
        let day = date.formatted(.iso8601.year().month().day())
        var name = template
            .replacingOccurrences(of: "{project}", with: project)
            .replacingOccurrences(of: "{item}", with: item)
            .replacingOccurrences(of: "{part}", with: isSelection ? "selection" : "master")
            .replacingOccurrences(of: "{date}", with: day)
        name = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = item }
        return name + "." + format.fileExtension
    }
}

enum AudioExport {
    /// Applies channel layout, sample rate and loudness choices.
    static func prepare(_ input: AudioData, options: ExportOptions) throws -> AudioData {
        var audio = input
        if let channels = options.channels, channels != audio.channelCount { audio = audio.matchingChannels(channels) }
        var targetRate = options.sampleRate ?? audio.sampleRate
        if options.format == .m4a && targetRate > 48_000 { targetRate = 48_000 }
        if options.format == .mp3 && ![24_000.0, 32_000, 44_100, 48_000, 22_050, 16_000].contains(targetRate) { targetRate = 44_100 }
        audio = try resample(audio, to: targetRate)
        if let target = options.loudness, let current = RackProcessor.integratedLoudness(audio) {
            var gain = pow(10, (target - current) / 20)
            let peak = audio.channels.reduce(Float(0)) { max($0, $1.reduce(0) { max($0, abs($1)) }) }
            let ceiling = pow(10, -1.0 / 20)
            if peak > 0, Double(peak) * gain > ceiling { gain = ceiling / Double(peak) }
            for channel in audio.channels.indices { for index in audio.channels[channel].indices { audio.channels[channel][index] *= Float(gain) } }
        }
        return audio
    }

    static func resample(_ audio: AudioData, to rate: Double) throws -> AudioData {
        guard abs(audio.sampleRate - rate) > 0.5, audio.frameCount > 0 else { return audio }
        let channels = AVAudioChannelCount(audio.channelCount)
        guard let inputFormat = AVAudioFormat(standardFormatWithSampleRate: audio.sampleRate, channels: channels),
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(audio.frameCount)),
              let inputData = input.floatChannelData else { throw AudifyError.noAudio }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        input.frameLength = AVAudioFrameCount(audio.frameCount)
        for channel in 0..<Int(channels) {
            audio.channels[channel].withUnsafeBufferPointer { inputData[channel].update(from: $0.baseAddress!, count: audio.frameCount) }
        }
        let capacity = AVAudioFrameCount(Double(audio.frameCount) * rate / audio.sampleRate) + 4096
        var result = Array(repeating: [Float](), count: Int(channels))
        var supplied = false
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity), let outputData = output.floatChannelData else { throw AudifyError.noAudio }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                if supplied { inputStatus.pointee = .endOfStream; return nil }
                supplied = true
                inputStatus.pointee = .haveData
                return input
            }
            if status == .error { throw error ?? AudifyError.noAudio }
            for channel in 0..<Int(channels) {
                result[channel].append(contentsOf: UnsafeBufferPointer(start: outputData[channel], count: Int(output.frameLength)))
            }
            if status == .endOfStream || output.frameLength == 0 { break }
        }
        return AudioData(channels: result, sampleRate: rate)
    }

    @MainActor
    static func write(_ audio: AudioData, to url: URL, options: ExportOptions, engine: VoiceEngine) async throws {
        switch options.format {
        case .wav:
            try await Task.detached { try audio.write(to: url, kind: .wav, bitDepth: options.bitDepth) }.value
        case .aiff:
            try await Task.detached { try audio.write(to: url, kind: .aiff, bitDepth: options.bitDepth) }.value
        case .m4a:
            try await Task.detached { try writeAAC(audio, to: url, bitRate: options.bitRate) }.value
        case .mp3:
            guard engine.state.isReady else { throw AudifyError.unsupportedExport("MP3") }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("audify-mp3-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try await Task.detached { try audio.write(to: temporary, kind: .wav, bitDepth: 16) }.value
            try? FileManager.default.removeItem(at: url)
            _ = try await engine.encodeMP3(source: temporary, destination: url, bitRate: options.bitRate)
        }
    }

    static func writeAAC(_ audio: AudioData, to url: URL, bitRate: Int) throws {
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: audio.sampleRate,
            AVNumberOfChannelsKey: audio.channelCount,
            AVEncoderBitRateKey: bitRate * 1000 / (audio.channelCount > 1 ? 1 : 2)
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk = 32_768
        var position = 0
        while position < audio.frameCount {
            let count = min(chunk, audio.frameCount - position)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
                  let data = buffer.floatChannelData else { throw AudifyError.noAudio }
            buffer.frameLength = AVAudioFrameCount(count)
            for channel in 0..<audio.channelCount {
                for index in 0..<count { data[channel][index] = min(1, max(-1, audio.channels[channel][position + index])) }
            }
            try file.write(from: buffer)
            position += count
        }
    }

    static func credits(for url: URL, item: String, voice: VoiceProfile?, options: ExportOptions, date: Date = Date()) -> String {
        var lines = ["Audify export", "File: \(url.lastPathComponent)", "Item: \(item)", "Exported: \(date.formatted(date: .long, time: .shortened))",
                     "Format: \(options.format.rawValue)"]
        if let voice {
            lines.append("Voice: \(voice.name)\(voice.isCloned ? " (cloned with Chatterbox on this Mac)" : " (Apple system voice)")")
            lines.append("Permission: \(voice.consent.rawValue)")
            lines.append("Source: \(voice.sourceNote)")
        }
        lines.append("Generated or edited audio. Cloned voices carry an inaudible Chatterbox watermark.")
        return lines.joined(separator: "\n") + "\n"
    }
}
