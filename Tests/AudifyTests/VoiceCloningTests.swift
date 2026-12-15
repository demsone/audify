import XCTest
@testable import Audify

final class VoiceCloningTests: XCTestCase {
    private func speechLike(seconds: Double, sampleRate: Double = 24_000, amplitude: Float = 0.5, gapsEvery: Double = 2) -> [Float] {
        let count = Int(seconds * sampleRate)
        return (0..<count).map { index in
            let time = Double(index) / sampleRate
            let inGap = time.truncatingRemainder(dividingBy: gapsEvery) > gapsEvery * 0.85
            return inGap ? 0 : amplitude * Float(sin(2 * Double.pi * 180 * time))
        }
    }

    func testCleanSpeechIsAGoodReference() {
        let analysis = ReferenceAudio.analyze(speechLike(seconds: 15), sampleRate: 24_000)
        XCTAssertEqual(analysis.grade, .good, analysis.issues.joined(separator: " | "))
        XCTAssertGreaterThan(analysis.speechSeconds, 10)
    }

    func testShortQuietOrClippedReferencesAreFlagged() {
        XCTAssertEqual(ReferenceAudio.analyze(speechLike(seconds: 3), sampleRate: 24_000).grade, .needsBetter)
        XCTAssertEqual(ReferenceAudio.analyze(speechLike(seconds: 15, amplitude: 0.02), sampleRate: 24_000).grade, .needsBetter)
        var clipped = speechLike(seconds: 15)
        for index in stride(from: 0, to: clipped.count, by: 50) { clipped[index] = 1 }
        let analysis = ReferenceAudio.analyze(clipped, sampleRate: 24_000)
        XCTAssertEqual(analysis.grade, .needsBetter)
        XCTAssertTrue(analysis.issues.contains { $0.hasPrefix("Distorted") })
    }

    func testBestWindowFindsTheSpeech() {
        let sampleRate = 8_000.0
        let silence = [Float](repeating: 0, count: Int(10 * sampleRate))
        let samples = silence + speechLike(seconds: 14, sampleRate: sampleRate, gapsEvery: 100) + silence
        let start = ReferenceAudio.bestWindowStart(samples, sampleRate: sampleRate)
        XCTAssertGreaterThanOrEqual(start, 9.5)
        XCTAssertLessThanOrEqual(start, 12.5)
        XCTAssertEqual(ReferenceAudio.bestWindowStart(speechLike(seconds: 8, sampleRate: sampleRate), sampleRate: sampleRate), 0)
    }

    func testReferenceWAVRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("audify-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("long.wav")
        try ReferenceAudio.writeWAV(speechLike(seconds: 20), sampleRate: 24_000, to: source)
        let prepared = try ReferenceAudio.prepare(source: source, windowStart: nil, voiceFolder: folder.appendingPathComponent("voice"))
        let reference = try ReferenceAudio.loadMono(prepared.reference)
        XCTAssertEqual(reference.sampleRate, 24_000)
        XCTAssertEqual(reference.duration, ReferenceAudio.windowLength, accuracy: 0.05)
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.original.path))
    }

    func testOlderLibrariesAndProjectsStillDecode() throws {
        let oldVoice = """
        {"accent":"en-AU","archived":false,"consent":"My own voice","favourite":false,"folder":"My Voices",
         "id":"\(UUID().uuidString)","language":"en-AU","name":"Karen","notes":"","sourceNote":"Mac","tags":["System"]}
        """
        let voice = try JSONDecoder.audify.decode(VoiceProfile.self, from: Data(oldVoice.utf8))
        XCTAssertFalse(voice.isCloned)
        XCTAssertNil(voice.referenceAnalysis)

        let oldDirection = """
        {"emotion":"Warm","emphasis":0.35,"energy":0.5,"pace":1,"pauses":0.4,"pronunciation":"","styleNotes":"","tone":"Natural"}
        """
        let direction = try JSONDecoder.audify.decode(DeliveryDirection.self, from: Data(oldDirection.utf8))
        XCTAssertEqual(direction.expressivenessValue, 0.5)
        XCTAssertEqual(direction.takeCountValue, 1)
    }

    func testModelsAreHonestAndStable() {
        XCTAssertEqual(VoiceModel.system.id, VoiceModel.systemID)
        let clone = VoiceModel.chatterbox.capability
        XCTAssertTrue(clone.referenceVoice)
        XCTAssertTrue(clone.emotion)
        XCTAssertFalse(clone.pitch)
        XCTAssertFalse(clone.cadence, "Chatterbox has no pace control, so Pace must stay off")
        XCTAssertFalse(clone.voiceConversion, "Voice conversion is not exposed in the UI yet")
    }

    func testEngineManifestShipsWithTheApp() throws {
        let manifest = try EngineResources.manifest()
        XCTAssertTrue(manifest.pythonURL.hasPrefix("https://"))
        XCTAssertEqual(manifest.pythonSHA256.count, 64)
        XCTAssertFalse(manifest.requirements.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try EngineResources.script().path))
    }

    func testEngineMessagesParse() {
        let progress = EngineMessage.parse(#"{"id":"a","event":"progress","done":1,"total":4,"message":"Speaking part 2 of 4"}"#)
        XCTAssertEqual(progress?.fraction, 0.25)
        let done = EngineMessage.parse(#"{"id":"a","ok":true,"result":{"path":"/tmp/x.wav","duration":3.5,"seed":7,"device":"mps"}}"#)
        XCTAssertEqual(done?.result?.duration, 3.5)
        XCTAssertEqual(done?.result?.seed, 7)
        let text = EngineMessage.parse(#"{"ok":true,"result":"selftest passed"}"#)
        XCTAssertEqual(text?.ok, true)
        XCTAssertNil(text?.result)
        XCTAssertNil(EngineMessage.parse("not json"))
    }

    func testPipLinesBecomeFriendlyProgress() {
        XCTAssertEqual(VoiceEngine.pipDetail(from: "Collecting torch==2.6.0"), "Fetching torch==2.6.0")
        XCTAssertNotNil(VoiceEngine.pipDetail(from: "Installing collected packages: a, b"))
        XCTAssertNil(VoiceEngine.pipDetail(from: "  Using cached something"))
    }
}
