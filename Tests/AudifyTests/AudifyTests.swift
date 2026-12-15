import XCTest
@testable import Audify

final class AudifyTests: XCTestCase {
    func testProjectRoundTripPreservesEditState() throws {
        var project = AudifyProject(name: "Narration")
        let source = URL(fileURLWithPath: "/tmp/reference.wav")
        var asset = AudioAsset(name: "Reference", sourceURL: source, duration: 8.5)
        asset.editOperations.append(EditOperation(kind: .fadeIn, start: 1, end: 2.5))
        project.audioAssets = [asset]
        project.activeAudioID = asset.id

        let data = try JSONEncoder.audify.encode(project)
        let decoded = try JSONDecoder.audify.decode(AudifyProject.self, from: data)

        XCTAssertEqual(decoded.name, "Narration")
        XCTAssertEqual(decoded.audioAssets.first?.editOperations.first?.kind, .fadeIn)
        XCTAssertEqual(decoded.activeAudioID, asset.id)
    }

    func testSelectionClampNeverEscapesAudio() {
        var selection = SelectionRange(start: -4, end: 32)
        selection.clamp(to: 12)
        XCTAssertEqual(selection.start, 0)
        XCTAssertEqual(selection.end, 12)
        XCTAssertTrue(selection.isValid)
    }

    func testSystemModelDoesNotPretendToSupportTransformations() {
        let capability = VoiceModel.system.capability
        XCTAssertTrue(capability.generation)
        XCTAssertFalse(capability.referenceVoice)
        XCTAssertFalse(capability.voiceConversion)
        XCTAssertFalse(capability.pitch)
        XCTAssertFalse(capability.enhancement)
    }
}
