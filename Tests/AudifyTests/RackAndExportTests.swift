import XCTest
@testable import Audify

final class RackAndExportTests: XCTestCase {
    private func sine(_ frequency: Double, amplitude: Float, seconds: Double, sampleRate: Double = 48_000, channels: Int = 1) -> AudioData {
        let samples = (0..<Int(seconds * sampleRate)).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / sampleRate)) }
        return AudioData(channels: Array(repeating: samples, count: channels), sampleRate: sampleRate)
    }

    func testLoudnessMeterMatchesTheStandardReference() throws {
        // A 1 kHz sine peaking at -20 dBFS measures about -23 LUFS (BS.1770).
        let loudness = try XCTUnwrap(RackProcessor.integratedLoudness(sine(1_000, amplitude: 0.1, seconds: 3)))
        XCTAssertEqual(loudness, -23.0, accuracy: 0.5)
    }

    func testLoudnessMatchReachesTarget() throws {
        var settings = EffectSettings()
        settings.loudnessMatch = true
        let (processed, report) = try RackProcessor.process(sine(1_000, amplitude: 0.05, seconds: 3), settings: settings)
        let after = try XCTUnwrap(RackProcessor.integratedLoudness(processed))
        XCTAssertEqual(after, RackProcessor.loudnessTarget, accuracy: 0.6)
        XCTAssertNotNil(report.loudnessBefore)
    }

    func testSpeedChangesLengthAndPitchKeepsIt() throws {
        let source = sine(220, amplitude: 0.3, seconds: 2)
        let faster = try RackProcessor.timePitch(source, semitones: 0, speed: 1.25)
        XCTAssertEqual(faster.duration, 1.6, accuracy: 0.1)
        let higher = try RackProcessor.timePitch(source, semitones: 3, speed: 1)
        XCTAssertEqual(higher.duration, 2, accuracy: 0.1)
    }

    func testNoiseGateLowersTheGapsButNotTheSpeech() {
        let sampleRate = 16_000.0
        var samples: [Float] = []
        for second in 0..<6 {
            for index in 0..<Int(sampleRate) {
                let noise = Float.random(in: -0.004...0.004)
                let speech = second.isMultiple(of: 2) ? 0.4 * Float(sin(2 * Double.pi * 200 * Double(index) / sampleRate)) : 0
                samples.append(speech + noise)
            }
        }
        var audio = AudioData(channels: [samples], sampleRate: sampleRate)
        RackProcessor.noiseGate(&audio, amount: 1)
        func rms(_ second: Int) -> Float {
            let slice = audio.channels[0][Int(Double(second) * sampleRate + 2_000)..<Int(Double(second + 1) * sampleRate - 2_000)]
            return (slice.reduce(0) { $0 + $1 * $1 } / Float(slice.count)).squareRoot()
        }
        XCTAssertLessThan(rms(1), 0.0012, "noise between phrases should drop")
        XCTAssertGreaterThan(rms(2), 0.25, "speech should be untouched")
    }

    func testNeutralRackChangesNothing() throws {
        let source = sine(440, amplitude: 0.2, seconds: 1)
        XCTAssertTrue(RackProcessor.isNeutral(EffectSettings()))
        XCTAssertEqual(try RackProcessor.process(source, settings: EffectSettings()).0, source)
    }

    func testExportPreparationResamplesAndDownmixes() throws {
        var options = ExportOptions()
        options.sampleRate = 24_000
        options.channels = 1
        let prepared = try AudioExport.prepare(sine(440, amplitude: 0.2, seconds: 2, channels: 2), options: options)
        XCTAssertEqual(prepared.sampleRate, 24_000)
        XCTAssertEqual(prepared.channelCount, 1)
        XCTAssertEqual(prepared.duration, 2, accuracy: 0.02)
    }

    func testAACExportWritesAPlayableFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audify-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try AudioExport.writeAAC(sine(440, amplitude: 0.3, seconds: 2, channels: 2), to: url, bitRate: 256)
        let loaded = try AudioData.load(url)
        XCTAssertEqual(loaded.duration, 2, accuracy: 0.1)
    }

    func testFileNameTemplate() {
        var options = ExportOptions()
        options.template = "{project} - {item} - {part}"
        options.format = .m4a
        XCTAssertEqual(options.fileName(project: "Book", item: "Ch/1", isSelection: true), "Book - Ch-1 - selection.m4a")
    }
}
