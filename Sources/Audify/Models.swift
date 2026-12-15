import Foundation

enum WorkspaceSection: String, CaseIterable, Identifiable, Codable {
    case home = "Home"
    case studio = "Studio"
    case editor = "Editor"
    case voices = "Voices"
    case audio = "Audio Library"
    case projects = "Projects"
    case models = "Models"
    case settings = "Settings"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .home: "house"
        case .studio: "waveform.badge.mic"
        case .editor: "waveform"
        case .voices: "person.wave.2"
        case .audio: "music.note.list"
        case .projects: "folder"
        case .models: "cpu"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct ModelCapability: Codable, Hashable {
    var generation = true
    var referenceVoice = false
    var voiceConversion = false
    var pitch = false
    var formant = false
    var cadence = true
    var emotion = false
    var accent = false
    var enhancement = false
    var pauses = false
    var variation = false
    var multipleTakes = false

    /// Plain-language list of what this model really does, for model cards and the Studio.
    var summary: [String] {
        var items: [String] = []
        if generation { items.append("Speech generation") }
        if referenceVoice { items.append("Voice cloning from a reference") }
        if emotion { items.append("Emotion intensity") }
        if cadence { items.append("Pace") }
        if pauses { items.append("Pause length") }
        if variation { items.append("Take variation") }
        if multipleTakes { items.append("Several takes at once") }
        if voiceConversion { items.append("Voice conversion") }
        if pitch { items.append("Pitch") }
        if enhancement { items.append("Enhancement") }
        return items
    }
}

struct VoiceModel: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var provider: String
    var detail: String
    var installed: Bool
    var diskSize: String
    var capability: ModelCapability

    static let systemID = UUID(uuidString: "6A1D2C3E-0000-4000-8000-000000000001")!
    static let chatterboxID = UUID(uuidString: "6A1D2C3E-0000-4000-8000-000000000002")!

    static let system = VoiceModel(
        id: systemID,
        name: "Apple System Voice",
        provider: "On-device",
        detail: "Fast local drafts using the voices installed in macOS.",
        installed: true,
        diskSize: "Built in",
        capability: .init(generation: true, referenceVoice: false, voiceConversion: false, pitch: false, formant: false, cadence: true, emotion: false, accent: false, enhancement: false)
    )

    /// Local voice cloning. "installed" is decided at runtime by VoiceEngine.
    static let chatterbox = VoiceModel(
        id: chatterboxID,
        name: "Chatterbox",
        provider: "On-device cloning",
        detail: "Clones a voice from a short recording and speaks any script with it. Runs privately on this Mac; recordings never leave it.",
        installed: false,
        diskSize: "About 5.5 GB",
        capability: .init(generation: true, referenceVoice: true, voiceConversion: false, pitch: false, formant: false, cadence: false, emotion: true, accent: false, enhancement: false, pauses: true, variation: true, multipleTakes: true)
    )
}

enum ConsentStatus: String, CaseIterable, Codable, Identifiable {
    case myVoice = "My own voice"
    case licensed = "Licensed voice"
    case permission = "Permission documented"
    var id: String { rawValue }
}

struct VoiceProfile: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var folder: String = "My Voices"
    var tags: [String] = []
    var language: String = "English"
    var accent: String = "System default"
    var notes: String = ""
    var consent: ConsentStatus = .myVoice
    var sourceNote: String = "Created from a voice installed on this Mac"
    var systemVoiceIdentifier: String?
    var referenceURL: URL?
    var preferredModelID: UUID?
    var archived = false
    var favourite = false
    // Added in 0.2.0. Optional so voice libraries saved by 0.1.0 still load.
    var originalReferenceURL: URL?
    var referenceAnalysis: ReferenceAnalysis?
    var referenceWindowStart: Double?
    var createdAt: Date?

    /// A voice made from a reference recording, spoken by the cloning model.
    var isCloned: Bool { referenceURL != nil }
}

struct DeliveryDirection: Codable, Hashable {
    var tone = "Natural"
    var emotion = "Neutral"
    var pace = 1.0
    var energy = 0.5
    var emphasis = 0.35
    var pauses = 0.4
    var pronunciation = ""
    var styleNotes = ""
    // Added in 0.2.0 for the cloning model. Optional so older projects still open.
    var expressiveness: Double?
    var steadiness: Double?
    var variation: Double?
    var takeCount: Int?

    /// Chatterbox "exaggeration": 0.25 is flat, 0.5 natural, above 1 very dramatic.
    var expressivenessValue: Double { get { expressiveness ?? 0.5 } set { expressiveness = newValue } }
    /// Chatterbox "cfg weight": lower is slower and looser, higher follows the reference more tightly.
    var steadinessValue: Double { get { steadiness ?? 0.5 } set { steadiness = newValue } }
    /// Chatterbox "temperature".
    var variationValue: Double { get { variation ?? 0.8 } set { variation = newValue } }
    var takeCountValue: Int { get { min(4, max(1, takeCount ?? 1)) } set { takeCount = min(4, max(1, newValue)) } }
    /// Silence between sentences, in seconds.
    var pauseSeconds: Double { 0.1 + pauses * 0.8 }

    static let emotionPresets: [(name: String, expressiveness: Double)] = [
        ("Neutral", 0.5), ("Calm", 0.35), ("Warm", 0.6), ("Bright", 0.8), ("Reflective", 0.4), ("Urgent", 1.0), ("Dramatic", 1.3)
    ]
}

struct ScriptSection: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var text: String
}

struct TakeRecord: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    var script: String
    var voiceID: UUID
    var voiceName: String
    var modelID: UUID
    var modelName: String
    var direction: DeliveryDirection
    var audioURL: URL
    var duration: Double
    var favourite = false
    var promoted = false
    // Added in 0.2.0: what is needed to reproduce a cloned take exactly.
    var seed: Int?
    var device: String?
}

enum EditKind: String, CaseIterable, Codable, Identifiable {
    case split = "Split"
    case cut = "Cut"
    case delete = "Delete"
    case trim = "Trim outside"
    case duplicate = "Duplicate"
    case silence = "Silence"
    case fadeIn = "Fade in"
    case fadeOut = "Fade out"
    case gain = "Gain"
    case normalize = "Normalize"
    case crossfade = "Crossfade"
    case paste = "Paste"
    var id: String { rawValue }
}

struct EditOperation: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var kind: EditKind
    var start: Double
    var end: Double
    var amount: Double = 1
    var createdAt: Date = Date()
    /// For paste: the copied audio, kept in Audify's library so the edit replays after reopening.
    var clipURL: URL?

    var summary: String {
        switch kind {
        case .gain:
            let decibels = 20 * log10(max(0.0001, amount))
            return String(format: "Gain %+.1f dB", decibels)
        case .split: return "Marker"
        default: return kind.rawValue
        }
    }
}

struct EffectSettings: Codable, Hashable {
    var pitch = 0.0
    var formant = 0.0
    var speed = 1.0
    var intensity = 0.5
    var noiseRemoval = 0.0
    var deEss = 0.0
    var enhancement = 0.0
    var loudnessMatch = false
}

struct AudioAsset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var sourceURL: URL
    var importedAt: Date = Date()
    var duration: Double
    var tags: [String] = []
    var favourite = false
    var editOperations: [EditOperation] = []
    var effects = EffectSettings()
}

struct AudifyProject: Identifiable, Codable, Hashable {
    static let fileExtension = "audifyproject"

    var id: UUID = UUID()
    var name: String = "Untitled Voice Project"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var script: String = ""
    var sections: [ScriptSection] = []
    var selectedSectionID: UUID?
    var selectedVoiceID: UUID?
    var selectedModelID: UUID?
    var direction = DeliveryDirection()
    var takes: [TakeRecord] = []
    var audioAssets: [AudioAsset] = []
    var activeAudioID: UUID?
    var projectURL: URL?
    var exportHistory: [URL] = []
}

struct SelectionRange: Codable, Hashable {
    var start: Double = 0
    var end: Double = 0

    var duration: Double { max(0, end - start) }
    var isValid: Bool { end > start }

    mutating func clamp(to duration: Double) {
        start = min(max(0, start), duration)
        end = min(max(start, end), duration)
    }
}

enum AudifyError: LocalizedError {
    case noAudio
    case noSelection
    case generationFailed
    case unsupportedExport(String)
    case recordingFailed
    case missingReference(String)

    var errorDescription: String? {
        switch self {
        case .noAudio: "Import or generate audio first."
        case .noSelection: "Drag across the waveform to select a range first."
        case .generationFailed: "The system voice could not create this take. Try another installed voice."
        case .unsupportedExport(let format): "\(format) export uses the encoder that comes with the voice engine. Install Chatterbox in Models, or choose WAV, AIFF, or M4A."
        case .recordingFailed: "Audify could not start recording. Check that a microphone is connected and allowed in System Settings › Privacy & Security › Microphone."
        case .missingReference(let name): "The reference recording for \(name) is missing. Open Voices and record or import it again."
        }
    }
}
