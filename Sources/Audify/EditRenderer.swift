import AVFoundation
import Foundation

/// Decoded audio held in memory: one array per channel.
struct AudioData: Sendable, Equatable {
    var channels: [[Float]]
    var sampleRate: Double

    var frameCount: Int { channels.first?.count ?? 0 }
    var duration: Double { sampleRate > 0 ? Double(frameCount) / sampleRate : 0 }
    var channelCount: Int { channels.count }

    static func silence(seconds: Double, sampleRate: Double, channels: Int) -> AudioData {
        AudioData(channels: Array(repeating: [Float](repeating: 0, count: Int(seconds * sampleRate)), count: max(1, channels)), sampleRate: sampleRate)
    }

    static func load(_ url: URL) throws -> AudioData {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            return AudioData(channels: [[]], sampleRate: format.sampleRate)
        }
        try file.read(into: buffer)
        guard let data = buffer.floatChannelData else { throw AudifyError.noAudio }
        let frames = Int(buffer.frameLength)
        let channels = (0..<Int(format.channelCount)).map { Array(UnsafeBufferPointer(start: data[$0], count: frames)) }
        return AudioData(channels: channels, sampleRate: format.sampleRate)
    }

    enum FileKind { case wav, aiff }

    /// Writes 24-bit PCM. Samples are limited to the legal range so gain can never wrap around.
    func write(to url: URL, kind: FileKind = .wav, bitDepth: Int = 24) throws {
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channelCount,
            AVLinearPCMBitDepthKey: bitDepth,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: kind == .aiff,
            AVLinearPCMIsNonInterleaved: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = max(1, frameCount)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
              let output = buffer.floatChannelData else { throw AudifyError.noAudio }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        for (index, channel) in channels.enumerated() where index < Int(file.processingFormat.channelCount) {
            for frame in 0..<channel.count { output[index][frame] = min(1, max(-1, channel[frame])) }
        }
        if frameCount > 0 { try file.write(from: buffer) }
    }

    func slice(_ range: Range<Int>) -> AudioData {
        let lower = max(0, min(frameCount, range.lowerBound))
        let upper = max(lower, min(frameCount, range.upperBound))
        return AudioData(channels: channels.map { Array($0[lower..<upper]) }, sampleRate: sampleRate)
    }

    func slice(seconds selection: SelectionRange) -> AudioData {
        slice(frame(selection.start)..<frame(selection.end))
    }

    func frame(_ seconds: Double) -> Int { max(0, min(frameCount, Int((seconds * sampleRate).rounded()))) }

    /// Matches another clip's channel layout so it can be pasted here.
    func matchingChannels(_ count: Int) -> AudioData {
        guard count != channelCount, let first = channels.first else { return self }
        if channelCount == 1 { return AudioData(channels: Array(repeating: first, count: count), sampleRate: sampleRate) }
        var mono = [Float](repeating: 0, count: frameCount)
        for channel in channels { for index in 0..<frameCount { mono[index] += channel[index] / Float(channelCount) } }
        return AudioData(channels: Array(repeating: mono, count: count), sampleRate: sampleRate)
    }

    func peaks(bins: Int) -> [Float] {
        guard frameCount > 0, bins > 0 else { return [] }
        let size = max(1, frameCount / bins)
        var result: [Float] = []
        result.reserveCapacity(bins + 1)
        var index = 0
        while index < frameCount {
            let end = min(frameCount, index + size)
            var peak: Float = 0
            for channel in channels { for frame in index..<end { peak = max(peak, abs(channel[frame])) } }
            result.append(min(1, peak))
            index = end
        }
        return result
    }
}

/// The result of applying an edit list to a source: audio plus where the markers ended up.
struct RenderedAudio: Sendable, Equatable {
    var audio: AudioData
    var markers: [Double]
}

/// Applies a non-destructive edit list to source audio. Each operation's times refer to the
/// timeline as it was when the operation was made, so the list replays exactly in order.
enum EditRenderer {
    /// Short fades at every splice so cuts and pastes never click.
    static let spliceFade: Double = 0.006

    static func render(_ source: AudioData, operations: [EditOperation], clip: (URL) -> AudioData? = { try? AudioData.load($0) }) -> RenderedAudio {
        var audio = source
        var markers: [Int] = []
        let declick = max(1, Int(spliceFade * source.sampleRate))

        for operation in operations {
            let start = audio.frame(min(operation.start, operation.end))
            let end = audio.frame(max(operation.start, operation.end))
            let hasRange = end > start
            switch operation.kind {
            case .split:
                markers.append(start)
            case .cut, .delete:
                guard hasRange else { continue }
                remove(&audio, start..<end, markers: &markers)
                smoothSplice(&audio, at: start, frames: declick)
            case .trim:
                guard hasRange else { continue }
                audio = audio.slice(start..<end)
                markers = markers.filter { $0 >= start && $0 <= end }.map { $0 - start }
                fade(&audio, 0..<min(declick, audio.frameCount), rising: true)
                fade(&audio, max(0, audio.frameCount - declick)..<audio.frameCount, rising: false)
            case .duplicate:
                guard hasRange else { continue }
                let copy = audio.slice(start..<end)
                insert(&audio, copy, at: end, markers: &markers)
                smoothSplice(&audio, at: end, frames: declick)
                smoothSplice(&audio, at: end + copy.frameCount, frames: declick)
            case .paste:
                guard let url = operation.clipURL, let loaded = clip(url), loaded.frameCount > 0,
                      abs(loaded.sampleRate - audio.sampleRate) < 1 else { continue }
                let pasted = loaded.matchingChannels(audio.channelCount)
                if hasRange { remove(&audio, start..<end, markers: &markers) }
                insert(&audio, pasted, at: start, markers: &markers)
                smoothSplice(&audio, at: start, frames: declick)
                smoothSplice(&audio, at: start + pasted.frameCount, frames: declick)
            case .silence:
                guard hasRange else { continue }
                for channel in audio.channels.indices { for frame in start..<end { audio.channels[channel][frame] = 0 } }
            case .fadeIn:
                guard hasRange else { continue }
                fade(&audio, start..<end, rising: true)
            case .fadeOut:
                guard hasRange else { continue }
                fade(&audio, start..<end, rising: false)
            case .gain:
                guard hasRange else { continue }
                let gain = Float(operation.amount)
                for channel in audio.channels.indices { for frame in start..<end { audio.channels[channel][frame] *= gain } }
            case .normalize:
                guard hasRange else { continue }
                var peak: Float = 0
                for channel in audio.channels { for frame in start..<end { peak = max(peak, abs(channel[frame])) } }
                guard peak > 0.0001 else { continue }
                let gain = Float(operation.amount > 0 && operation.amount < 1 ? operation.amount : 0.977) / peak
                for channel in audio.channels.indices { for frame in start..<end { audio.channels[channel][frame] *= gain } }
            case .crossfade:
                continue // Older projects only; splices are smoothed automatically now.
            }
        }
        let sampleRate = audio.sampleRate
        return RenderedAudio(audio: audio, markers: markers.sorted().map { Double($0) / sampleRate })
    }

    private static func remove(_ audio: inout AudioData, _ range: Range<Int>, markers: inout [Int]) {
        for channel in audio.channels.indices { audio.channels[channel].removeSubrange(range) }
        let length = range.count
        markers = markers.compactMap { marker in
            if marker < range.lowerBound { return marker }
            if marker >= range.upperBound { return marker - length }
            return nil
        }
    }

    private static func insert(_ audio: inout AudioData, _ clip: AudioData, at position: Int, markers: inout [Int]) {
        for channel in audio.channels.indices {
            let source = clip.channels[min(channel, clip.channelCount - 1)]
            audio.channels[channel].insert(contentsOf: source, at: position)
        }
        markers = markers.map { $0 >= position ? $0 + clip.frameCount : $0 }
    }

    private static func fade(_ audio: inout AudioData, _ range: Range<Int>, rising: Bool) {
        guard range.count > 0 else { return }
        let length = Float(range.count)
        for channel in audio.channels.indices {
            for frame in range {
                let progress = Float(frame - range.lowerBound) / length
                let shaped = sin(progress * .pi / 2)
                audio.channels[channel][frame] *= rising ? shaped : (1 - shaped * shaped).squareRoot()
            }
        }
    }

    private static func smoothSplice(_ audio: inout AudioData, at position: Int, frames: Int) {
        guard audio.frameCount > 0 else { return }
        fade(&audio, max(0, position - frames)..<min(audio.frameCount, position), rising: false)
        fade(&audio, min(audio.frameCount, position)..<min(audio.frameCount, position + frames), rising: true)
    }
}
