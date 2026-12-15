import XCTest
@testable import Audify

final class EditRendererTests: XCTestCase {
    /// One second per value, so every second of the source is easy to recognise.
    private func ramp(_ values: [Float], sampleRate: Double = 1_000) -> AudioData {
        let samples = values.flatMap { Array(repeating: $0, count: Int(sampleRate)) }
        return AudioData(channels: [samples, samples], sampleRate: sampleRate)
    }

    private func value(_ audio: AudioData, at seconds: Double) -> Float {
        audio.channels[0][min(audio.frameCount - 1, Int(seconds * audio.sampleRate))]
    }

    func testCutRemovesTimeAndMovesLaterAudioUp() {
        let source = ramp([0.1, 0.2, 0.3, 0.4])
        let rendered = EditRenderer.render(source, operations: [EditOperation(kind: .cut, start: 1, end: 2)])
        XCTAssertEqual(rendered.audio.duration, 3, accuracy: 0.001)
        XCTAssertEqual(value(rendered.audio, at: 0.5), 0.1, accuracy: 0.0001)
        XCTAssertEqual(value(rendered.audio, at: 1.5), 0.3, accuracy: 0.0001)
        XCTAssertEqual(source.duration, 4, "the source must never change")
    }

    func testTrimDuplicateAndOrderOfOperations() {
        let source = ramp([0.1, 0.2, 0.3, 0.4])
        let rendered = EditRenderer.render(source, operations: [
            EditOperation(kind: .trim, start: 1, end: 3),      // 0.2, 0.3
            EditOperation(kind: .duplicate, start: 0, end: 1)  // 0.2, 0.2, 0.3
        ])
        XCTAssertEqual(rendered.audio.duration, 3, accuracy: 0.001)
        XCTAssertEqual(value(rendered.audio, at: 1.5), 0.2, accuracy: 0.0001)
        XCTAssertEqual(value(rendered.audio, at: 2.5), 0.3, accuracy: 0.0001)
    }

    func testLevelEditsStayInsideTheirRange() {
        let source = ramp([0.5, 0.5, 0.5])
        let rendered = EditRenderer.render(source, operations: [
            EditOperation(kind: .silence, start: 0, end: 1),
            EditOperation(kind: .gain, start: 1, end: 2, amount: 0.5),
            EditOperation(kind: .normalize, start: 2, end: 3)
        ])
        XCTAssertEqual(value(rendered.audio, at: 0.5), 0)
        XCTAssertEqual(value(rendered.audio, at: 1.5), 0.25, accuracy: 0.0001)
        XCTAssertEqual(value(rendered.audio, at: 2.5), 0.977, accuracy: 0.001)
    }

    func testFadesStartAndEndSilent() {
        let source = ramp([0.8, 0.8])
        let rendered = EditRenderer.render(source, operations: [
            EditOperation(kind: .fadeIn, start: 0, end: 1),
            EditOperation(kind: .fadeOut, start: 1, end: 2)
        ])
        XCTAssertEqual(rendered.audio.channels[0][0], 0, accuracy: 0.001)
        XCTAssertEqual(value(rendered.audio, at: 0.999), 0.8, accuracy: 0.01)
        XCTAssertEqual(rendered.audio.channels[0].last ?? 1, 0, accuracy: 0.01)
    }

    func testPasteInsertsAndMarkersFollowTheEdits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("audify-render-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clipURL = folder.appendingPathComponent("clip.wav")
        let clip = ramp([0.9])
        var paste = EditOperation(kind: .paste, start: 1, end: 1)
        paste.clipURL = clipURL
        let rendered = EditRenderer.render(ramp([0.1, 0.2, 0.3]), operations: [
            EditOperation(kind: .split, start: 2, end: 2),
            paste,
            EditOperation(kind: .cut, start: 0, end: 1)
        ], clip: { $0 == clipURL ? clip : nil })
        // 0.1 | 0.9 | 0.2 | 0.3 → cut first second → 0.9 | 0.2 | 0.3
        XCTAssertEqual(rendered.audio.duration, 3, accuracy: 0.001)
        XCTAssertEqual(value(rendered.audio, at: 0.5), 0.9, accuracy: 0.0001)
        XCTAssertEqual(rendered.markers.count, 1)
        XCTAssertEqual(rendered.markers[0], 2, accuracy: 0.001, "marker at 2 s moves +1 for the paste, -1 for the cut")
    }

    func testRenderWritesAndReloads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audify-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = ramp([0.25, -0.5], sampleRate: 8_000)
        try source.write(to: url)
        let loaded = try AudioData.load(url)
        XCTAssertEqual(loaded.channelCount, 2)
        XCTAssertEqual(loaded.duration, 2, accuracy: 0.001)
        XCTAssertEqual(loaded.channels[1][12_000], -0.5, accuracy: 0.001)
    }

    func testEditListRoundTripsThroughAProjectFile() throws {
        var asset = AudioAsset(name: "Take", sourceURL: URL(fileURLWithPath: "/tmp/take.wav"), duration: 4)
        var paste = EditOperation(kind: .paste, start: 1, end: 1)
        paste.clipURL = URL(fileURLWithPath: "/tmp/clip.wav")
        asset.editOperations = [EditOperation(kind: .cut, start: 0, end: 1), paste]
        var project = AudifyProject(name: "Edit")
        project.audioAssets = [asset]
        let decoded = try JSONDecoder.audify.decode(AudifyProject.self, from: JSONEncoder.audify.encode(project))
        let restored = decoded.audioAssets[0].editOperations
        XCTAssertEqual(restored.map(\.id), asset.editOperations.map(\.id))
        XCTAssertEqual(restored.map(\.kind), [.cut, .paste])
        XCTAssertEqual(restored.map(\.start), [0, 1])
        XCTAssertEqual(restored.last?.clipURL, paste.clipURL)
    }
}
