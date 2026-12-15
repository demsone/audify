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
    @Published private(set) var timelineDuration: Double = 0
    @Published private(set) var markers: [Double] = []
    @Published private(set) var isRendering = false
    @Published private(set) var redoStack: [EditOperation] = []
    @Published private(set) var clipboardClip: URL?
    @Published var rackBypassed = false
    @Published private(set) var rackReport = RackReport()
    @Published private(set) var userPresets: [RackPreset] = []
    @Published var exportRequest: ExportRequest?
    @Published private(set) var isConverting = false
    private var effectsTask: Task<Void, Never>?
    private(set) var renderedURL: URL?
    private var renderedData: AudioData?
    private var sourceCache: (url: URL, data: AudioData)?
    private var renderTask: Task<Void, Never>?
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
    private var rendersURL: URL {
        let url = applicationSupport.appendingPathComponent("Renders", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private var clipsURL: URL {
        let url = applicationSupport.appendingPathComponent("Audio/Clips", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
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
        loadPresets()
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
        redoStack = []
        guard activeAudio != nil else {
            waveform = []; selection = .init(); timelineDuration = 0; markers = []; renderedURL = nil; renderedData = nil
            return
        }
        rerender(resetSelection: true)
    }

    /// Replays the active audio's edit list over its untouched source and refreshes waveform and playback.
    func rerender(resetSelection: Bool = false) {
        guard let asset = activeAudio else { return }
        renderTask?.cancel()
        let id = asset.id
        let source = asset.sourceURL
        let operations = asset.editOperations
        let effects = asset.effects
        let useRack = !rackBypassed && !RackProcessor.isNeutral(effects)
        let cached = sourceCache?.url == source ? sourceCache?.data : nil
        let destination = rendersURL.appendingPathComponent("\(id.uuidString)-\(UUID().uuidString.prefix(8)).wav")
        isRendering = true
        renderTask = Task { [weak self] in
            do {
                let output = try await Task.detached(priority: .userInitiated) { () throws -> (AudioData, RenderedAudio, [Float], RackReport) in
                    let data = try cached ?? AudioData.load(source)
                    var rendered = EditRenderer.render(data, operations: operations)
                    var report = RackReport()
                    if useRack {
                        let processed = try RackProcessor.process(rendered.audio, settings: effects)
                        rendered.audio = processed.0
                        report = processed.1
                        rendered.markers = rendered.markers.map { $0 / max(0.5, effects.speed) }
                    }
                    try rendered.audio.write(to: destination)
                    return (data, rendered, rendered.audio.peaks(bins: 16_000), report)
                }.value
                guard let self else { return }
                guard !Task.isCancelled, self.activeAudio?.id == id else {
                    try? FileManager.default.removeItem(at: destination)
                    return
                }
                self.sourceCache = (source, output.0)
                self.playback.unload()
                if let old = self.renderedURL, old != destination { try? FileManager.default.removeItem(at: old) }
                self.renderedURL = destination
                self.renderedData = output.1.audio
                self.waveform = output.2
                self.markers = output.1.markers
                self.rackReport = output.3
                self.timelineDuration = output.1.audio.duration
                if resetSelection {
                    self.selection = SelectionRange(start: 0, end: min(self.timelineDuration, max(0.5, self.timelineDuration * 0.3)))
                    self.playback.seek(to: 0)
                } else {
                    self.selection.clamp(to: self.timelineDuration)
                    if self.playback.currentTime > self.timelineDuration { self.playback.seek(to: 0) }
                }
                self.isRendering = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.isRendering = false
                self.show(error)
            }
        }
    }

    private var playbackURL: URL? { renderedURL ?? activeAudio?.sourceURL }

    func playPause() {
        guard let url = playbackURL else { show(AudifyError.noAudio); return }
        do { try playback.playPause(url: url) } catch { show(error) }
    }

    func playSelection(loop: Bool) {
        guard let url = playbackURL else { show(AudifyError.noAudio); return }
        do { try playback.playSelection(url: url, selection: selection, loop: loop) } catch { show(error) }
    }

    func seek(to seconds: Double) {
        if renderedURL != nil, let url = playbackURL, !playback.isPlaying {
            try? playback.playPause(url: url)
            playback.pause()
        }
        playback.seek(to: seconds)
    }

    func selectAll() {
        guard timelineDuration > 0 else { return }
        selection = SelectionRange(start: 0, end: timelineDuration)
    }

    /// Edits are stored on the timeline before the rack; a speed change in the rack stretches what you see.
    private var rackTimeScale: Double {
        guard let effects = activeAudio?.effects, !rackBypassed, !RackProcessor.isNeutral(effects) else { return 1 }
        return max(0.5, effects.speed)
    }

    private func appendEdit(_ operation: EditOperation) {
        guard let id = project.activeAudioID, let index = project.audioAssets.firstIndex(where: { $0.id == id }) else {
            show(AudifyError.noAudio); return
        }
        var operation = operation
        operation.start *= rackTimeScale
        operation.end *= rackTimeScale
        project.audioAssets[index].editOperations.append(operation)
        redoStack = []
        scheduleAutosave()
        rerender()
    }

    func addEdit(_ kind: EditKind, amount: Double = 1) {
        if kind == .split { addMarker(); return }
        guard selection.isValid else { show(AudifyError.noSelection); return }
        if kind == .cut { copySelection(announce: false) }
        playback.stop()
        appendEdit(EditOperation(kind: kind, start: selection.start, end: selection.end, amount: amount))
        switch kind {
        case .cut, .delete: selection = SelectionRange(start: selection.start, end: selection.start)
        case .trim: selection = SelectionRange(start: 0, end: selection.duration)
        default: break
        }
        toast(kind == .gain ? EditOperation(kind: .gain, start: 0, end: 0, amount: amount).summary : "\(kind.rawValue) applied")
    }

    func addMarker() {
        let position = playback.currentTime > 0 ? playback.currentTime : selection.start
        appendEdit(EditOperation(kind: .split, start: position, end: position))
        toast("Marker added")
    }

    func applyGain(decibels: Double) {
        addEdit(.gain, amount: pow(10, decibels / 20))
    }

    func copySelection(announce: Bool = true) {
        guard selection.isValid, let data = renderedData else { show(AudifyError.noSelection); return }
        let clip = data.slice(seconds: selection)
        let url = clipsURL.appendingPathComponent("clip-\(UUID().uuidString).wav")
        do {
            try clip.write(to: url)
            clipboardClip = url
            if announce { toast("Copied \(selection.duration.formatted(.number.precision(.fractionLength(1)))) s") }
        } catch { show(error) }
    }

    func cutSelection() { addEdit(.cut) }

    func paste() {
        guard let clip = clipboardClip else { toast("Copy a selection first"); return }
        let start = selection.isValid ? selection.start : playback.currentTime
        let end = selection.isValid ? selection.end : start
        var operation = EditOperation(kind: .paste, start: start, end: end)
        operation.clipURL = clip
        playback.stop()
        appendEdit(operation)
        toast("Pasted")
    }

    var canUndo: Bool { !(activeAudio?.editOperations.isEmpty ?? true) }
    var canRedo: Bool { !redoStack.isEmpty }

    func undoEdit() {
        guard let id = project.activeAudioID,
              let index = project.audioAssets.firstIndex(where: { $0.id == id }),
              let last = project.audioAssets[index].editOperations.popLast() else { return }
        redoStack.append(last)
        playback.stop()
        scheduleAutosave()
        rerender()
        toast("Undid \(last.summary.lowercased())")
    }

    func redoEdit() {
        guard let id = project.activeAudioID,
              let index = project.audioAssets.firstIndex(where: { $0.id == id }),
              let next = redoStack.popLast() else { return }
        project.audioAssets[index].editOperations.append(next)
        playback.stop()
        scheduleAutosave()
        rerender()
        toast("Redid \(next.summary.lowercased())")
    }

    func removeEdit(_ operation: EditOperation) {
        guard let id = project.activeAudioID,
              let index = project.audioAssets.firstIndex(where: { $0.id == id }) else { return }
        project.audioAssets[index].editOperations.removeAll { $0.id == operation.id }
        redoStack = []
        scheduleAutosave()
        rerender()
    }

    func updateEffects(_ effects: EffectSettings) {
        guard let id = project.activeAudioID,
              let index = project.audioAssets.firstIndex(where: { $0.id == id }) else { return }
        project.audioAssets[index].effects = effects
        scheduleAutosave()
        effectsTask?.cancel()
        effectsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.rerender()
        }
    }

    func setRackBypassed(_ bypassed: Bool) {
        guard rackBypassed != bypassed else { return }
        let wasPlaying = playback.isPlaying
        rackBypassed = bypassed
        rerender()
        if wasPlaying { toast(bypassed ? "Hearing without the rack" : "Hearing with the rack") }
    }

    // MARK: Rack presets

    private var presetsURL: URL { applicationSupport.appendingPathComponent("RackPresets.json") }

    private func loadPresets() {
        guard let data = try? Data(contentsOf: presetsURL),
              let decoded = try? JSONDecoder.audify.decode([RackPreset].self, from: data) else { return }
        userPresets = decoded
    }

    func saveCurrentAsPreset(named name: String) {
        guard let effects = activeAudio?.effects else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        userPresets.removeAll { $0.name == trimmed }
        userPresets.append(RackPreset(name: trimmed, settings: effects))
        do { try JSONEncoder.audify.encode(userPresets).write(to: presetsURL, options: .atomic) } catch { show(error) }
        toast("Preset saved")
    }

    func deletePreset(_ preset: RackPreset) {
        userPresets.removeAll { $0.id == preset.id }
        try? JSONEncoder.audify.encode(userPresets).write(to: presetsURL, options: .atomic)
    }

    // MARK: Voice conversion

    /// Re-voices the current timeline with a cloned voice. The result is a new audio item; the original stays.
    func convertActiveAudio(to voice: VoiceProfile) {
        guard let asset = activeAudio, let source = renderedURL ?? activeAudio?.sourceURL else { show(AudifyError.noAudio); return }
        guard let reference = voice.referenceURL, FileManager.default.fileExists(atPath: reference.path) else {
            show(AudifyError.missingReference(voice.name)); return
        }
        let destination = takesURL.appendingPathComponent("\(UUID().uuidString).wav")
        isConverting = true
        generationMessage = "Converting to \(voice.name)…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.engine.convert(source: source, reference: reference, destination: destination) { _ in }
                let converted = AudioAsset(name: "\(asset.name) as \(voice.name)", sourceURL: destination,
                                           duration: result.duration ?? AudioInspector.duration(of: destination),
                                           tags: ["Converted", voice.name])
                self.project.audioAssets.append(converted)
                self.project.activeAudioID = converted.id
                self.reloadActiveAudio()
                self.scheduleAutosave()
                self.toast("Converted to \(voice.name)")
            } catch {
                self.show(error)
            }
            self.isConverting = false
        }
    }

    func exportSelection() {
        guard selection.isValid else { show(AudifyError.noSelection); return }
        section = .editor
        exportRequest = ExportRequest(selection: selection)
    }

    func exportMaster() {
        guard activeAudio != nil else { show(AudifyError.noAudio); return }
        section = .editor
        exportRequest = ExportRequest(selection: nil)
    }

    /// Called by the export sheet once the person has chosen the format and options.
    func performExport(_ request: ExportRequest, options: ExportOptions) {
        guard let audio = activeAudio, let data = renderedData else { show(AudifyError.noAudio); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [options.format.contentType]
        panel.nameFieldStringValue = options.fileName(project: project.name, item: audio.name, isSelection: request.selection != nil)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let clip = request.selection.map { data.slice(seconds: $0) } ?? data
        guard clip.frameCount > 0 else { show(AudifyError.noSelection); return }
        let voice = project.takes.first { $0.audioURL == audio.sourceURL }.flatMap { take in voices.first { $0.id == take.voiceID } }
        let engine = self.engine
        toast("Exporting…")
        Task { [weak self] in
            do {
                let prepared = try await Task.detached(priority: .userInitiated) { try AudioExport.prepare(clip, options: options) }.value
                try await AudioExport.write(prepared, to: url, options: options, engine: engine)
                if options.includeCredits {
                    try AudioExport.credits(for: url, item: audio.name, voice: voice, options: options).write(to: url.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
                }
                guard let self else { return }
                self.project.exportHistory.append(url)
                self.scheduleAutosave()
                NSWorkspace.shared.activateFileViewerSelecting([url])
                self.toast("Export complete")
            } catch {
                self?.show(error)
            }
        }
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
