import AVFoundation
import Foundation

/// A second-order filter (RBJ Audio EQ Cookbook).
struct Biquad {
    var b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double) {
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0; self.a1 = a1 / a0; self.a2 = a2 / a0
    }

    static func highPass(_ frequency: Double, q: Double = 0.7071, sampleRate: Double) -> Biquad {
        let w = 2 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let alpha = sin(w) / (2 * q), c = cos(w)
        return Biquad(b0: (1 + c) / 2, b1: -(1 + c), b2: (1 + c) / 2, a0: 1 + alpha, a1: -2 * c, a2: 1 - alpha)
    }

    static func peaking(_ frequency: Double, gainDB: Double, q: Double, sampleRate: Double) -> Biquad {
        let a = pow(10, gainDB / 40), w = 2 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let alpha = sin(w) / (2 * q), c = cos(w)
        return Biquad(b0: 1 + alpha * a, b1: -2 * c, b2: 1 - alpha * a, a0: 1 + alpha / a, a1: -2 * c, a2: 1 - alpha / a)
    }

    static func highShelf(_ frequency: Double, gainDB: Double, q: Double = 0.7071, sampleRate: Double) -> Biquad {
        let a = pow(10, gainDB / 40), w = 2 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let alpha = sin(w) / (2 * q), c = cos(w), root = 2 * a.squareRoot() * alpha
        return Biquad(b0: a * ((a + 1) + (a - 1) * c + root), b1: -2 * a * ((a - 1) + (a + 1) * c), b2: a * ((a + 1) + (a - 1) * c - root),
                      a0: (a + 1) - (a - 1) * c + root, a1: 2 * ((a - 1) - (a + 1) * c), a2: (a + 1) - (a - 1) * c - root)
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }

    mutating func process(_ samples: inout [Float]) {
        for index in samples.indices { samples[index] = Float(process(Double(samples[index]))) }
    }
}

/// What the rack did, in plain words, for the UI.
struct RackReport: Sendable, Equatable {
    var steps: [String] = []
    var loudnessBefore: Double?
    var loudnessAfter: Double?
}

/// The manipulation rack. Everything here is Apple audio processing on this Mac:
/// AVAudioUnitTimePitch for pitch and speed, and Audify's own filters for clean-up and loudness.
enum RackProcessor {
    static let loudnessTarget = -16.0

    static func isNeutral(_ settings: EffectSettings) -> Bool {
        settings.pitch == 0 && abs(settings.speed - 1) < 0.001 && settings.noiseRemoval == 0 && settings.deEss == 0
            && settings.enhancement == 0 && !settings.loudnessMatch
    }

    static func process(_ input: AudioData, settings: EffectSettings) throws -> (AudioData, RackReport) {
        var audio = input
        var report = RackReport()
        guard audio.frameCount > 0, !isNeutral(settings) else { return (audio, report) }

        if settings.pitch != 0 || abs(settings.speed - 1) >= 0.001 {
            audio = try timePitch(audio, semitones: settings.pitch, speed: settings.speed)
            if settings.pitch != 0 { report.steps.append(String(format: "Pitch %+.1f semitones", settings.pitch)) }
            if abs(settings.speed - 1) >= 0.001 { report.steps.append(String(format: "Speed %.2f×", settings.speed)) }
        }
        if settings.noiseRemoval > 0 || settings.enhancement > 0 || settings.deEss > 0 {
            for channel in audio.channels.indices {
                var filter = Biquad.highPass(75, sampleRate: audio.sampleRate)
                filter.process(&audio.channels[channel])
            }
            report.steps.append("Rumble filter below 75 Hz")
        }
        if settings.noiseRemoval > 0 {
            noiseGate(&audio, amount: settings.noiseRemoval)
            report.steps.append("Noise gate between phrases")
        }
        if settings.deEss > 0 {
            deEss(&audio, amount: settings.deEss)
            report.steps.append("De-esser")
        }
        if settings.enhancement > 0 {
            for channel in audio.channels.indices {
                var presence = Biquad.peaking(3_200, gainDB: settings.enhancement * 5, q: 0.9, sampleRate: audio.sampleRate)
                var air = Biquad.highShelf(10_000, gainDB: settings.enhancement * 3, sampleRate: audio.sampleRate)
                presence.process(&audio.channels[channel])
                air.process(&audio.channels[channel])
            }
            report.steps.append("Presence and air EQ")
        }
        if settings.loudnessMatch {
            let before = integratedLoudness(audio)
            report.loudnessBefore = before
            if let before {
                var gain = pow(10, (loudnessTarget - before) / 20)
                let peak = audio.channels.reduce(Float(0)) { max($0, $1.reduce(0) { max($0, abs($1)) }) }
                let ceiling = pow(10, -1.0 / 20)
                if peak > 0, Double(peak) * gain > ceiling { gain = ceiling / Double(peak) }
                for channel in audio.channels.indices { for index in audio.channels[channel].indices { audio.channels[channel][index] *= Float(gain) } }
                report.loudnessAfter = integratedLoudness(audio)
                report.steps.append(String(format: "Loudness %.1f → %.1f LUFS", before, report.loudnessAfter ?? before))
            }
        }
        return (audio, report)
    }

    // MARK: Pitch and speed

    static func timePitch(_ input: AudioData, semitones: Double, speed: Double) throws -> AudioData {
        let channels = AVAudioChannelCount(max(1, input.channelCount))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: channels),
              let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.frameCount)),
              let sourceData = source.floatChannelData else { throw AudifyError.noAudio }
        source.frameLength = AVAudioFrameCount(input.frameCount)
        for channel in 0..<Int(channels) {
            input.channels[channel].withUnsafeBufferPointer { sourceData[channel].update(from: $0.baseAddress!, count: input.frameCount) }
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let shifter = AVAudioUnitTimePitch()
        shifter.pitch = Float(semitones * 100)
        shifter.rate = Float(min(2, max(0.5, speed)))
        engine.attach(player)
        engine.attach(shifter)
        engine.connect(player, to: shifter, format: format)
        engine.connect(shifter, to: engine.mainMixerNode, format: format)
        let block: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: block)
        try engine.start()
        defer { engine.stop() }
        player.scheduleBuffer(source, completionHandler: nil)
        player.play()

        let latency = Int((shifter.latency + engine.mainMixerNode.latency) * input.sampleRate)
        let expected = Int(Double(input.frameCount) / Double(shifter.rate)) + latency
        guard let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: block),
              let outputData = output.floatChannelData else { throw AudifyError.noAudio }
        var rendered = Array(repeating: [Float](), count: Int(channels))
        for index in rendered.indices { rendered[index].reserveCapacity(expected) }
        var attempts = 0
        while rendered[0].count < expected && attempts < 1_000_000 {
            attempts += 1
            let frames = AVAudioFrameCount(min(Int(block), expected - rendered[0].count))
            let status = try engine.renderOffline(frames, to: output)
            switch status {
            case .success:
                for channel in 0..<Int(channels) {
                    rendered[channel].append(contentsOf: UnsafeBufferPointer(start: outputData[channel], count: Int(output.frameLength)))
                }
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                continue
            case .error:
                throw AudifyError.generationFailed
            @unknown default:
                throw AudifyError.generationFailed
            }
        }
        let trimmed = rendered.map { Array($0.dropFirst(min(latency, $0.count))) }
        return AudioData(channels: trimmed, sampleRate: input.sampleRate)
    }

    // MARK: Clean-up

    private static func envelope(_ audio: AudioData) -> [Float] {
        var detector = [Float](repeating: 0, count: audio.frameCount)
        for channel in audio.channels { for index in 0..<channel.count { detector[index] = max(detector[index], abs(channel[index])) } }
        return detector
    }

    /// Lowers the noise between phrases. Amount 1 means up to 18 dB less noise.
    static func noiseGate(_ audio: inout AudioData, amount: Double) {
        let sampleRate = audio.sampleRate
        let window = max(1, Int(sampleRate * 0.01))
        let detector = envelope(audio)
        var levels: [Float] = []
        var index = 0
        while index < detector.count {
            let end = min(detector.count, index + window)
            var sum: Float = 0
            for frame in index..<end { sum += detector[frame] * detector[frame] }
            levels.append((sum / Float(end - index)).squareRoot())
            index = end
        }
        let sorted = levels.sorted()
        guard let floor = sorted.isEmpty ? nil : sorted[sorted.count / 10], floor > 0 else { return }
        let threshold = floor * Float(2 + amount * 4)
        let closed = Float(pow(10, -amount * 18 / 20))
        let attack = Float(exp(-1 / (0.004 * sampleRate)))
        let release = Float(exp(-1 / (0.08 * sampleRate)))
        var gain: Float = 1
        for frame in 0..<audio.frameCount {
            let open = levels[min(levels.count - 1, frame / window)] >= threshold
            let target: Float = open ? 1 : closed
            let coefficient = target > gain ? attack : release
            gain = target + (gain - target) * coefficient
            for channel in audio.channels.indices { audio.channels[channel][frame] *= gain }
        }
    }

    /// Softens harsh "s" sounds by turning down 5.5 kHz and above only while they are loud.
    static func deEss(_ audio: inout AudioData, amount: Double) {
        let sampleRate = audio.sampleRate
        guard sampleRate > 12_000 else { return }
        let floorGain = Float(pow(10, -amount * 12 / 20))
        let attack = Float(exp(-1 / (0.002 * sampleRate)))
        let release = Float(exp(-1 / (0.06 * sampleRate)))
        for channel in audio.channels.indices {
            var split = Biquad.highPass(5_500, sampleRate: sampleRate)
            var highEnvelope: Float = 0, fullEnvelope: Float = 0
            for index in audio.channels[channel].indices {
                let sample = audio.channels[channel][index]
                let high = Float(split.process(Double(sample)))
                let highLevel = abs(high), fullLevel = abs(sample)
                highEnvelope = highLevel + (highEnvelope - highLevel) * (highLevel > highEnvelope ? attack : release)
                fullEnvelope = fullLevel + (fullEnvelope - fullLevel) * (fullLevel > fullEnvelope ? attack : release)
                let ratio = fullEnvelope > 0.0001 ? highEnvelope / fullEnvelope : 0
                let gain = ratio > 0.35 ? max(floorGain, 0.35 / ratio) : 1
                audio.channels[channel][index] = sample - high * (1 - gain)
            }
        }
    }

    // MARK: Loudness (ITU-R BS.1770 integrated loudness)

    static func integratedLoudness(_ audio: AudioData) -> Double? {
        let sampleRate = audio.sampleRate
        let block = Int(0.4 * sampleRate), hop = Int(0.1 * sampleRate)
        guard audio.frameCount >= block, block > 0 else { return nil }
        var weighted: [[Double]] = []
        for channel in audio.channels {
            var shelf = Biquad.highShelf(1_681.97, gainDB: 4, q: 0.7071, sampleRate: sampleRate)
            var highPass = Biquad.highPass(38.13, q: 0.5003, sampleRate: sampleRate)
            weighted.append(channel.map { highPass.process(shelf.process(Double($0))) })
        }
        var blocks: [Double] = []
        var start = 0
        while start + block <= audio.frameCount {
            var sum = 0.0
            for channel in weighted { for index in start..<(start + block) { sum += channel[index] * channel[index] } }
            blocks.append(sum / Double(block))
            start += hop
        }
        func loudness(_ meanSquare: Double) -> Double { -0.691 + 10 * log10(max(meanSquare, 1e-12)) }
        let absolute = blocks.filter { loudness($0) > -70 }
        guard !absolute.isEmpty else { return nil }
        let relativeGate = loudness(absolute.reduce(0, +) / Double(absolute.count)) - 10
        let gated = absolute.filter { loudness($0) > relativeGate }
        guard !gated.isEmpty else { return nil }
        return loudness(gated.reduce(0, +) / Double(gated.count))
    }
}

struct RackPreset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var settings: EffectSettings
    var builtIn = false

    static let builtIns: [RackPreset] = [
        RackPreset(name: "Clean voice", settings: EffectSettings(noiseRemoval: 0.4, deEss: 0.3, enhancement: 0.2, loudnessMatch: true), builtIn: true),
        RackPreset(name: "Podcast", settings: EffectSettings(noiseRemoval: 0.3, deEss: 0.4, enhancement: 0.45, loudnessMatch: true), builtIn: true),
        RackPreset(name: "Deeper", settings: EffectSettings(pitch: -2), builtIn: true),
        RackPreset(name: "Brighter", settings: EffectSettings(pitch: 1.5, enhancement: 0.3), builtIn: true),
        RackPreset(name: "Slower", settings: EffectSettings(speed: 0.9), builtIn: true)
    ]
}
