import AppKit
import AVFoundation
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class AppStore: ObservableObject {
    @Published var section: WorkspaceSection = .studio
    @Published var project = AudifyProject()
    @Published var voices: [VoiceProfile] = []
    @Published var models: [VoiceModel] = [.system, .chatterbox]
    @Published var selection = SelectionRange()
    @Published var waveform: [Float] = []
    @Published var isGenerating = false
    @Published var generationMessage = "Ready"
    @Published var generationProgress: Double?
    @Published var searchText = ""
    @Published var showingEffects = true
    @Published var errorMessage: String?
    @Published var toastMessage: String?

    let playback = AudioPlaybackController()
    let engine = VoiceEngine()
    private let generator = SystemVoiceGenerator()
    private var generationTask: Task<Void, Never>?
    private var autosaveTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    private var applicationSupport: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Audify", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private var libraryURL: URL { applicationSupport.appendingPathComponent("Library.json") }
    private var takesURL: URL {
        let url = applicationSupport.appendingPathComponent("Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    var voicesFolder: URL {
        let url = applicationSupport.appendingPathComponent("Voices", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    init() {
        playback.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        engine.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        loadLibrary()
        if voices.isEmpty { seedSystemVoices() }
        project.selectedVoiceID = voices.first?.id
        project.selectedModelID = models.first?.id
    }

    var selectedVoice: VoiceProfile? {
        voices.first { $0.id == project.selectedVoiceID }
    }

    /// The model follows the voice: cloned voices speak through Chatterbox, Mac voices through Apple's synthesizer.
    var selectedModel: VoiceModel {
        model(for: selectedVoice)
    }

    func model(for voice: VoiceProfile?) -> VoiceModel {
        guard let voice, voice.isCloned else { return .system }
        var model = VoiceModel.chatterbox
        model.installed = engine.state.isReady
        return model
    }

    var activeAudio: AudioAsset? {
        project.audioAssets.first { $0.id == project.activeAudioID }
    }

    func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.saveProject(silent: true)
        }
    }

    func newProject() {
        playback.stop()
        project = AudifyProject(selectedVoiceID: voices.first?.id, selectedModelID: models.first?.id)
        selection = .init()
        waveform = []
        section = .studio
        toast("New project ready")
    }

    func saveProject(silent: Bool = false) {
        if project.projectURL == nil {
            if silent { return }
            saveProjectAs()
            return
        }
        do {
            project.updatedAt = Date()
            let data = try JSONEncoder.audify.encode(project)
            try data.write(to: project.projectURL!, options: .atomic)
            if !silent { toast("Project saved") }
        } catch { show(error) }
    }

    func saveProjectAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: AudifyProject.fileExtension) ?? .data]
        panel.nameFieldStringValue = "\(project.name).\(AudifyProject.fileExtension)"
        if panel.runModal() == .OK, let url = panel.url {
            project.projectURL = url
            saveProject()
        }
    }

    func openProject() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: AudifyProject.fileExtension) ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let decoded = try JSONDecoder.audify.decode(AudifyProject.self, from: Data(contentsOf: url))
            project = decoded
            project.projectURL = url
            reloadActiveAudio()
            toast("Project opened")
        } catch { show(error) }
    }

    func revealProject() {
        guard let url = project.projectURL else { saveProjectAs(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func importScript() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText, .commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            project.script = try String(contentsOf: url)
            scheduleAutosave()
            toast("Script imported")
        } catch { show(error) }
    }

    func addScriptSection() {
        let section = ScriptSection(title: "Section \(project.sections.count + 1)", text: project.script)
        project.sections.append(section)
        project.selectedSectionID = section.id
        scheduleAutosave()
    }

    func generateTake() {
        guard !isGenerating else { return }
        let text = project.sections.first(where: { $0.id == project.selectedSectionID })?.text ?? project.script
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let voice = selectedVoice else {
            errorMessage = "Write a script and choose a voice before generating."
            return
        }
        if voice.isCloned { generateClonedTakes(text: text, voice: voice); return }
        isGenerating = true
        generationProgress = nil
        generationMessage = "Rendering on this Mac…"
        let takeID = UUID()
        let destination = takesURL.appendingPathComponent("\(takeID.uuidString).aiff")
        Task {
            do {
                try await generator.generate(text: text, voiceIdentifier: voice.systemVoiceIdentifier, rate: Float(project.direction.pace), destination: destination)
                let duration = AudioInspector.duration(of: destination)
                let take = TakeRecord(id: takeID, name: "Take \(project.takes.count + 1)", script: text, voiceID: voice.id, voiceName: voice.name, modelID: selectedModel.id, modelName: selectedModel.name, direction: project.direction, audioURL: destination, duration: duration)
                project.takes.insert(take, at: 0)
                promoteToEditor(take)
                isGenerating = false
                generationMessage = "Take ready"
                scheduleAutosave()
                toast("Take generated")
            } catch {
                isGenerating = false
                generationMessage = "Generation stopped"
                show(error)
            }
        }
    }

    private func generateClonedTakes(text: String, voice: VoiceProfile) {
        guard engine.state.isReady else {
            errorMessage = EngineError.notInstalled.localizedDescription
            return
        }
        guard let reference = voice.referenceURL, FileManager.default.fileExists(atPath: reference.path) else {
            show(AudifyError.missingReference(voice.name))
            return
        }
        let direction = project.direction
        let count = direction.takeCountValue
        isGenerating = true
        generationProgress = 0
        generationMessage = "Preparing…"
        generationTask = Task { [weak self] in
            guard let self else { return }
            var made: [TakeRecord] = []
            do {
                for index in 0..<count {
                    try Task.checkCancellation()
                    let takeID = UUID()
                    let destination = self.takesURL.appendingPathComponent("\(takeID.uuidString).wav")
                    let seed = Int.random(in: 1..<Int(Int32.max))
                    let request = CloneGenerationRequest(text: text, reference: reference, destination: destination,
                                                         exaggeration: direction.expressivenessValue, cfgWeight: direction.steadinessValue,
                                                         temperature: direction.variationValue, pause: direction.pauseSeconds, seed: seed)
                    let prefix = count > 1 ? "Take \(index + 1) of \(count) · " : ""
                    let result = try await self.engine.generate(request) { progress in
                        self.generationMessage = prefix + progress.message
                        if let fraction = progress.fraction {
                            self.generationProgress = (Double(index) + fraction) / Double(count)
                        }
                    }
                    let duration = result.duration ?? AudioInspector.duration(of: destination)
                    var model = VoiceModel.chatterbox
                    model.installed = true
                    let take = TakeRecord(id: takeID, name: "Take \(self.project.takes.count + 1)", script: text, voiceID: voice.id,
                                          voiceName: voice.name, modelID: model.id, modelName: model.name, direction: direction,
                                          audioURL: destination, duration: duration, seed: result.seed ?? seed, device: result.device)
                    self.project.takes.insert(take, at: 0)
                    made.append(take)
                    self.scheduleAutosave()
                }
                if let first = made.first { self.promoteToEditor(first) }
                self.generationMessage = count > 1 ? "\(count) takes ready" : "Take ready"
                self.toast(count > 1 ? "\(count) takes generated" : "Take generated")
            } catch EngineError.cancelled {
                self.generationMessage = made.isEmpty ? "Stopped" : "Stopped after \(made.count) take\(made.count == 1 ? "" : "s")"
            } catch is CancellationError {
                self.generationMessage = "Stopped"
            } catch {
                self.generationMessage = "Generation stopped"
                self.show(error)
            }
            if let warning = self.engine.warning { self.toast(warning) }
            self.isGenerating = false
            self.generationProgress = nil
            self.generationTask = nil
        }
    }

    func stopGenerating() {
        guard isGenerating else { return }
        generationMessage = "Stopping after this sentence…"
        engine.cancelGeneration()
        generationTask?.cancel()
    }

    func playTake(_ take: TakeRecord) {
        do { try playback.playPause(url: take.audioURL) } catch { show(error) }
    }

    func favouriteTake(_ take: TakeRecord) {
        guard let index = project.takes.firstIndex(where: { $0.id == take.id }) else { return }
        project.takes[index].favourite.toggle()
        scheduleAutosave()
    }

    func promoteToEditor(_ take: TakeRecord) {
        if let index = project.takes.firstIndex(where: { $0.id == take.id }) {
            for i in project.takes.indices { project.takes[i].promoted = false }
            project.takes[index].promoted = true
        }
        let asset = AudioAsset(name: take.name, sourceURL: take.audioURL, duration: take.duration, tags: ["Generated", take.voiceName])
        project.audioAssets.append(asset)
        project.activeAudioID = asset.id
        reloadActiveAudio()
    }

    func importAudio() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.wav, .aiff, .mp3, .mpeg4Audio, .audio]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            let destination = applicationSupport.appendingPathComponent("Audio", isDirectory: true)
                .appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: destination)
                let asset = AudioAsset(name: url.deletingPathExtension().lastPathComponent, sourceURL: destination, duration: AudioInspector.duration(of: destination))
                project.audioAssets.append(asset)
                project.activeAudioID = asset.id
            } catch { show(error) }
        }
        reloadActiveAudio()
        scheduleAutosave()
        toast("Audio imported")
    }

    func selectAudio(_ asset: AudioAsset, openEditor: Bool = false) {
        project.activeAudioID = asset.id
        reloadActiveAudio()
        if openEditor { section = .editor }
    }

    func reloadActiveAudio() {
        playback.stop()
        guard let activeAudio else { waveform = []; selection = .init(); return }
        waveform = AudioInspector.waveform(url: activeAudio.sourceURL)
        selection = SelectionRange(start: 0, end: min(activeAudio.duration, max(0.5, activeAudio.duration * 0.3)))
    }

    func playPause() {
        guard let audio = activeAudio else { show(AudifyError.noAudio); return }
        do { try playback.playPause(url: audio.sourceURL) } catch { show(error) }
    }

    func playSelection(loop: Bool) {
        guard let audio = activeAudio else { show(AudifyError.noAudio); return }
        do { try playback.playSelection(url: audio.sourceURL, selection: selection, loop: loop) } catch { show(error) }
    }

    func addEdit(_ kind: EditKind, amount: Double = 1) {
        guard selection.isValid, let id = project.activeAudioID,
              let index = project.audioAssets.firstIndex(where: { $0.id == id }) else {
            show(AudifyError.noSelection); return
        }
        project.audioAssets[index].editOperations.append(.init(kind: kind, start: selection.start, end: selection.end, amount: amount))
        scheduleAutosave()
        toast("\(kind.rawValue) added")
    }

    func undoEdit() {
        guard let id = project.activeAudioID,
              let index = project.audioAssets.firstIndex(where: { $0.id == id }),
              !project.audioAssets[index].editOperations.isEmpty else { return }
        project.audioAssets[index].editOperations.removeLast()
        scheduleAutosave()
        toast("Last edit removed")
    }

    func updateEffects(_ effects: EffectSettings) {
        guard let id = project.activeAudioID,
              let index = project.audioAssets.firstIndex(where: { $0.id == id }) else { return }
        project.audioAssets[index].effects = effects
        scheduleAutosave()
    }

    func exportSelection() { export(selection: selection.isValid ? selection : nil) }
    func exportMaster() { export(selection: nil) }

    private func export(selection: SelectionRange?) {
        guard let audio = activeAudio else { show(AudifyError.noAudio); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav, .aiff]
        panel.nameFieldStringValue = "\(audio.name)-\(selection == nil ? "master" : "selection").wav"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AudioExporter.exportPCM(source: audio.sourceURL, destination: url, selection: selection, operations: audio.editOperations)
            project.exportHistory.append(url)
            scheduleAutosave()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            toast("Export complete")
        } catch { show(error) }
    }

    func addSystemVoice(name: String, identifier: String, consent: ConsentStatus, source: String) {
        voices.append(.init(name: name, notes: "Local macOS voice", consent: consent, sourceNote: source, systemVoiceIdentifier: identifier, preferredModelID: models.first?.id))
        saveLibrary()
        toast("Voice saved")
    }

    /// Creates a cloned voice from a recording or imported file. Consent details are required by the sheet.
    func createClonedVoice(name: String, consent: ConsentStatus, sourceNote: String, notes: String, source: URL, windowStart: Double?) -> Bool {
        let voiceID = UUID()
        let folder = voicesFolder.appendingPathComponent(voiceID.uuidString, isDirectory: true)
        let secured = source.startAccessingSecurityScopedResource()
        defer { if secured { source.stopAccessingSecurityScopedResource() } }
        do {
            let prepared = try ReferenceAudio.prepare(source: source, windowStart: windowStart, voiceFolder: folder)
            var voice = VoiceProfile(id: voiceID, name: name, folder: "Cloned Voices", tags: ["Cloned"], language: "English",
                                     accent: "From reference", notes: notes, consent: consent, sourceNote: sourceNote,
                                     systemVoiceIdentifier: nil, referenceURL: prepared.reference, preferredModelID: VoiceModel.chatterboxID)
            voice.originalReferenceURL = prepared.original
            voice.referenceAnalysis = prepared.analysis
            voice.referenceWindowStart = prepared.windowStart
            voice.createdAt = Date()
            voices.insert(voice, at: 0)
            saveLibrary()
            project.selectedVoiceID = voice.id
            toast("\(name) saved")
            return true
        } catch {
            try? FileManager.default.removeItem(at: folder)
            show(error)
            return false
        }
    }

    /// Re-cuts the reference from the kept original at a new start time.
    func updateReferenceWindow(_ voice: VoiceProfile, start: Double) {
        guard let index = voices.firstIndex(where: { $0.id == voice.id }), let original = voice.originalReferenceURL,
              let folder = voice.referenceURL?.deletingLastPathComponent() else { return }
        do {
            let prepared = try ReferenceAudio.prepare(source: original, windowStart: start, voiceFolder: folder)
            voices[index].referenceAnalysis = prepared.analysis
            voices[index].referenceWindowStart = prepared.windowStart
            saveLibrary()
            toast("Reference updated")
        } catch { show(error) }
    }

    func playReference(_ voice: VoiceProfile) {
        guard let url = voice.referenceURL else { return }
        do { try playback.playPause(url: url) } catch { show(error) }
    }

    func revealVoice(_ voice: VoiceProfile) {
        guard let url = voice.referenceURL ?? voice.originalReferenceURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func renameVoice(_ voice: VoiceProfile, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = voices.firstIndex(where: { $0.id == voice.id }) else { return }
        voices[index].name = trimmed
        saveLibrary()
    }

    func duplicateVoice(_ voice: VoiceProfile) {
        var copy = voice
        copy.id = UUID()
        copy.name += " Copy"
        voices.append(copy)
        saveLibrary()
    }

    func archiveVoice(_ voice: VoiceProfile) {
        guard let index = voices.firstIndex(where: { $0.id == voice.id }) else { return }
        voices[index].archived = true
        saveLibrary()
    }

    func revealLibrary() { NSWorkspace.shared.open(applicationSupport) }

    private func seedSystemVoices() {
        let available = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        let preferred = available.prefix(5)
        voices = preferred.map {
            VoiceProfile(name: $0.name, tags: ["System", $0.language], language: $0.language, accent: $0.language, systemVoiceIdentifier: $0.identifier, preferredModelID: models.first?.id)
        }
        if voices.isEmpty { voices = [.init(name: "Mac Voice")] }
        saveLibrary()
    }

    private func saveLibrary() {
        do { try JSONEncoder.audify.encode(voices).write(to: libraryURL, options: .atomic) } catch { show(error) }
    }

    private func loadLibrary() {
        guard let data = try? Data(contentsOf: libraryURL),
              let decoded = try? JSONDecoder.audify.decode([VoiceProfile].self, from: data) else { return }
        voices = decoded
    }

    private func show(_ error: Error) { errorMessage = error.localizedDescription }
    private func toast(_ message: String) {
        toastMessage = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if self?.toastMessage == message { self?.toastMessage = nil }
        }
    }
}

extension JSONEncoder {
    static var audify: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var audify: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
