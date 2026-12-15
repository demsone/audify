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
}

struct VoiceModel: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var provider: String
    var detail: String
    var installed: Bool
    var diskSize: String
    var capability: ModelCapability

    static let system = VoiceModel(
        name: "Apple System Voice",
        provider: "On-device",
        detail: "Fast local drafts using the voices installed in macOS.",
        installed: true,
        diskSize: "Built in",
        capability: .init(generation: true, referenceVoice: false, voiceConversion: false, pitch: false, formant: false, cadence: true, emotion: false, accent: false, enhancement: false)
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
    var id: String { rawValue }
}

struct EditOperation: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var kind: EditKind
    var start: Double
    var end: Double
    var amount: Double = 1
    var createdAt: Date = Date()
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

    var errorDescription: String? {
        switch self {
        case .noAudio: "Import or generate audio first."
        case .noSelection: "Drag across the waveform to select a range first."
        case .generationFailed: "The system voice could not create this take. Try another installed voice."
        case .unsupportedExport(let format): "This Mac has no \(format) encoder available. Choose WAV, AIFF, or M4A."
        }
    }
}
