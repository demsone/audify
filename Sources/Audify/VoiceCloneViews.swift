import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Clone a voice

struct CloneVoiceSheet: View {
    @ObservedObject var store: AppStore
    @StateObject private var recorder = VoiceRecorder()
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var consent: ConsentStatus = .myVoice
    @State private var sourceNote = CloneVoiceSheet.defaultSourceNote(for: .myVoice)
    @State private var notes = ""
    @State private var confirmed = false

    @State private var source: URL?
    @State private var mono: ReferenceAudio.Mono?
    @State private var analysis: ReferenceAnalysis?
    @State private var waveform: [Float] = []
    @State private var windowStart: Double = 0
    @State private var loading = false
    @State private var loadError: String?
    @State private var saving = false

    static let readingPrompt = """
    The morning light came slowly over the hills, and with it the sound of the town waking up. \
    I made a cup of coffee, opened the window, and listened. Somewhere a dog was barking, a car door closed, \
    and a neighbour laughed at something I couldn't quite hear. It's funny how the ordinary moments are the ones you remember. \
    Would you believe I still think about that morning? I do. Every single time it rains.
    """

    static func defaultSourceNote(for consent: ConsentStatus) -> String {
        switch consent {
        case .myVoice: "My own voice, recorded by me"
        case .licensed: "Licensed voice: "
        case .permission: "Used with written permission from "
        }
    }

    private var duration: Double { mono?.duration ?? 0 }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && source != nil && confirmed && !loading && !saving
            && !recorder.isRecording && sourceNote.trimmingCharacters(in: .whitespaces).count > 3
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Clone a voice").font(.title2.bold())
                Text("Record or import 15 to 30 seconds of one person speaking naturally. Audify learns the voice from it, privately on this Mac.")
                    .foregroundStyle(AudifyTheme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            Divider().overlay(AudifyTheme.line)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    referencePanel
                    detailsPanel
                    if !store.engine.state.isReady {
                        Label("You can save this voice now. To speak with it, install Chatterbox in Models (one time, about 5.5 GB).", systemImage: "info.circle")
                            .font(.caption).foregroundStyle(AudifyTheme.secondary)
                    }
                }
                .padding(24)
            }

            Divider().overlay(AudifyTheme.line)
            HStack {
                if saving { ProgressView().controlSize(.small); Text("Saving…").font(.caption).foregroundStyle(AudifyTheme.secondary) }
                Spacer()
                Button("Cancel") { recorder.stop(); store.playback.stop(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save voice") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(18)
        }
        .frame(width: 640, height: 720)
        .background(AudifyTheme.canvas)
        .onChange(of: consent) { _, newValue in
            if [ConsentStatus.myVoice, .licensed, .permission].map(Self.defaultSourceNote(for:)).contains(sourceNote) {
                sourceNote = Self.defaultSourceNote(for: newValue)
            }
        }
        .onChange(of: windowStart) { _, _ in reanalyze() }
        .onDisappear { recorder.stop(); store.playback.stop() }
    }

    // MARK: Reference

    @ViewBuilder private var referencePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "Reference recording", detail: "Quiet room, one speaker, no music. Speak the way you want the voice to sound.")
            if recorder.isRecording {
                recordingView
            } else if loading {
                HStack { ProgressView().controlSize(.small); Text("Listening to the recording…").foregroundStyle(AudifyTheme.secondary) }
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else if source != nil {
                loadedView
            } else {
                emptyView
            }
            if recorder.permissionDenied {
                HStack {
                    Label("Audify isn't allowed to use the microphone.", systemImage: "mic.slash").foregroundStyle(AudifyTheme.coral)
                    Spacer()
                    Button("Open Privacy Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(url) }
                    }
                }.font(.caption)
            }
            if let loadError {
                Label(loadError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(AudifyTheme.coral)
            }
        }
        .audifyPanel()
    }

    private var emptyView: some View {
        HStack(spacing: 12) {
            BigChoice(title: "Record now", detail: "Use this Mac's microphone", symbol: "mic.fill", color: AudifyTheme.coral) { startRecording() }
            BigChoice(title: "Choose a file", detail: "WAV, AIFF, MP3 or M4A", symbol: "square.and.arrow.down", color: AudifyTheme.signal) { chooseFile() }
        }
    }

    private var recordingView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Read this aloud in your natural voice").font(.caption.weight(.semibold)).foregroundStyle(AudifyTheme.secondary)
            Text(Self.readingPrompt)
                .font(.system(size: 16, design: .serif)).lineSpacing(4)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(AudifyTheme.raised, in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 12) {
                Circle().fill(AudifyTheme.coral).frame(width: 10, height: 10)
                Text(timecode(recorder.elapsed) + " / " + timecode(VoiceRecorder.maximumDuration)).font(.caption.monospacedDigit())
                LevelMeter(level: recorder.level).frame(height: 8)
                Button("Stop", systemImage: "stop.fill") { stopRecording() }
                    .buttonStyle(PrimaryButtonStyle(color: AudifyTheme.coral))
            }
            Text(recorder.elapsed < 10 ? "Keep going: aim for at least 15 seconds." : "Good length. Stop whenever you finish the paragraph.")
                .font(.caption2).foregroundStyle(AudifyTheme.secondary)
        }
    }

    private var loadedView: some View {
        VStack(alignment: .leading, spacing: 12) {
            ReferenceWaveform(peaks: waveform, duration: duration, windowStart: windowStart, windowLength: ReferenceAudio.windowLength)
                .frame(height: 70)
            HStack {
                Text(source?.lastPathComponent ?? "").font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(timecode(duration)).font(.caption.monospacedDigit()).foregroundStyle(AudifyTheme.secondary)
            }.foregroundStyle(AudifyTheme.secondary)
            if duration > ReferenceAudio.windowLength + 0.5 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Audify uses the highlighted \(Int(ReferenceAudio.windowLength)) seconds. It picked the part with the most speech; drag to choose another.")
                        .font(.caption2).foregroundStyle(AudifyTheme.secondary)
                    Slider(value: $windowStart, in: 0...max(0.01, duration - ReferenceAudio.windowLength))
                }
            }
            HStack(spacing: 10) {
                Button("Play reference", systemImage: store.playback.isPlaying ? "stop.fill" : "play.fill") { togglePreview() }
                Button("Record again", systemImage: "mic") { startRecording() }
                Button("Choose another file…") { chooseFile() }
                Spacer()
                if let analysis { GradePill(grade: analysis.grade) }
            }
            if let analysis, !analysis.issues.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(analysis.issues, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(AudifyTheme.secondary)
                    }
                }
            }
        }
    }

    // MARK: Details

    private var detailsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Voice details", detail: "Permission and source stay attached to the voice and its exports.")
            Form {
                TextField("Name", text: $name, prompt: Text("For example: Diego, narration"))
                Picker("Permission", selection: $consent) { ForEach(ConsentStatus.allCases) { Text($0.rawValue).tag($0) } }
                TextField("Source", text: $sourceNote, prompt: Text("Who recorded it and on what terms"))
                TextField("Notes", text: $notes, prompt: Text("Optional: delivery, microphone, anything useful"))
                Toggle("I confirm this is my own voice, a licensed voice, or one I have documented permission to use.", isOn: $confirmed)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(minHeight: 250)
        }
        .audifyPanel()
    }

    // MARK: Actions

    private func startRecording() {
        store.playback.stop()
        loadError = nil
        Task {
            do { try await recorder.start() } catch { loadError = error.localizedDescription }
        }
    }

    private func stopRecording() {
        if let url = recorder.stop() { load(url) }
    }

    private func chooseFile() {
        store.playback.stop()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.wav, .aiff, .mp3, .mpeg4Audio, .audio]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a recording of one person speaking"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }

    private func load(_ url: URL) {
        loading = true
        loadError = nil
        Task {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            do {
                let loaded = try await Task.detached { try ReferenceAudio.loadMono(url) }.value
                let start = ReferenceAudio.bestWindowStart(loaded.samples, sampleRate: loaded.sampleRate)
                mono = loaded
                source = url
                waveform = Self.peaks(loaded.samples, bins: 420)
                windowStart = start
                reanalyze()
            } catch {
                loadError = "Audify couldn't read that file. Try a WAV, AIFF, MP3 or M4A recording."
            }
            loading = false
        }
    }

    private func reanalyze() {
        guard let mono else { analysis = nil; return }
        let clip = ReferenceAudio.slice(mono, start: windowStart, length: ReferenceAudio.windowLength)
        analysis = ReferenceAudio.analyze(clip, sampleRate: mono.sampleRate)
    }

    private func togglePreview() {
        guard let source else { return }
        if store.playback.isPlaying { store.playback.stop(); return }
        let end = min(duration, windowStart + ReferenceAudio.windowLength)
        try? store.playback.playSelection(url: source, selection: SelectionRange(start: windowStart, end: end), loop: false)
    }

    private func save() {
        guard let source else { return }
        saving = true
        store.playback.stop()
        let start = duration > ReferenceAudio.windowLength ? windowStart : 0
        if store.createClonedVoice(name: name.trimmingCharacters(in: .whitespaces), consent: consent,
                                   sourceNote: sourceNote.trimmingCharacters(in: .whitespaces), notes: notes,
                                   source: source, windowStart: start) {
            dismiss()
        }
        saving = false
    }

    static func peaks(_ samples: [Float], bins: Int) -> [Float] {
        guard !samples.isEmpty, bins > 0 else { return [] }
        let size = max(1, samples.count / bins)
        var result: [Float] = []
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + size)
            var peak: Float = 0
            for sample in index..<end { peak = max(peak, abs(samples[sample])) }
            result.append(peak)
            index = end
        }
        let ceiling = result.max() ?? 1
        return ceiling > 0 ? result.map { $0 / ceiling } : result
    }
}

func timecode(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    return String(format: "%d:%02d", total / 60, total % 60)
}

private struct BigChoice: View {
    let title: String; let detail: String; let symbol: String; let color: Color; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(color)
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(AudifyTheme.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
            .padding(16)
            .background(AudifyTheme.raised, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(AudifyTheme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct LevelMeter: View {
    let level: Float
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AudifyTheme.raised)
                Capsule()
                    .fill(LinearGradient(colors: [AudifyTheme.mint, AudifyTheme.signal, AudifyTheme.coral], startPoint: .leading, endPoint: .trailing))
                    .frame(width: proxy.size.width * CGFloat(level))
                    .animation(.linear(duration: 0.05), value: level)
            }
        }
    }
}

struct GradePill: View {
    let grade: ReferenceGrade
    var body: some View {
        StatusPill(text: grade.rawValue, color: color)
    }
    private var color: Color {
        switch grade {
        case .good: AudifyTheme.mint
        case .usable: AudifyTheme.signal
        case .needsBetter: AudifyTheme.coral
        }
    }
}

struct ReferenceWaveform: View {
    let peaks: [Float]
    let duration: Double
    let windowStart: Double
    let windowLength: Double

    var body: some View {
        Canvas { context, size in
            let showsWindow = duration > windowLength
            if showsWindow, duration > 0 {
                let x = CGFloat(windowStart / duration) * size.width
                let width = CGFloat(min(windowLength, duration - windowStart) / duration) * size.width
                let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(AudifyTheme.signal.opacity(0.16)))
                context.stroke(Path(roundedRect: rect, cornerRadius: 6), with: .color(AudifyTheme.signal.opacity(0.6)), lineWidth: 1)
            }
            guard !peaks.isEmpty else { return }
            var path = Path()
            for (index, peak) in peaks.enumerated() {
                let x = CGFloat(index) / CGFloat(max(1, peaks.count - 1)) * size.width
                let height = max(1.5, CGFloat(peak) * size.height * 0.9)
                path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
            }
            context.stroke(path, with: .linearGradient(Gradient(colors: [AudifyTheme.signal, AudifyTheme.violet]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)), lineWidth: 1)
        }
        .background(AudifyTheme.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Engine card in Models

struct EngineModelCard: View {
    @ObservedObject var engine: VoiceEngine
    @State private var confirmingRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: "person.wave.2.fill").font(.title2).foregroundStyle(AudifyTheme.violet)
                    .frame(width: 44, height: 44).background(AudifyTheme.violet.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("Chatterbox").font(.headline); statusPill }
                    Text(VoiceModel.chatterbox.detail).font(.caption).foregroundStyle(AudifyTheme.secondary)
                    Text(VoiceModel.chatterbox.capability.summary.joined(separator: " · ")).font(.caption2).foregroundStyle(AudifyTheme.violet)
                }
                Spacer()
                actions
            }
            stateDetail
        }
        .audifyPanel()
        .confirmationDialog("Remove Chatterbox?", isPresented: $confirmingRemove) {
            Button("Remove engine and model", role: .destructive) { engine.remove() }
        } message: {
            Text("This frees \(ByteCountFormatter.string(fromByteCount: engine.diskBytes, countStyle: .file)). Your cloned voices and their recordings are kept; install again to use them.")
        }
    }

    @ViewBuilder private var statusPill: some View {
        switch engine.state {
        case .ready: StatusPill(text: "Installed", color: AudifyTheme.mint)
        case .installing: StatusPill(text: "Installing", color: AudifyTheme.signal)
        case .failed: StatusPill(text: "Needs attention", color: AudifyTheme.coral)
        case .unsupported: StatusPill(text: "Not supported", color: AudifyTheme.secondary)
        case .notInstalled, .checking: StatusPill(text: "Not installed", color: AudifyTheme.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        switch engine.state {
        case .notInstalled:
            Button("Install", systemImage: "arrow.down.circle") { engine.install() }.buttonStyle(PrimaryButtonStyle(color: AudifyTheme.violet))
        case .failed:
            HStack { Button("View log") { engine.openLog() }; Button("Try again") { engine.install() }.buttonStyle(PrimaryButtonStyle()) }
        case .installing:
            Button("Cancel") { engine.cancelInstall() }
        case .ready:
            Menu {
                Button("Show in Finder") { engine.revealInFinder() }
                Button("View engine log") { engine.openLog() }
                if engine.isRunning { Button("Free memory now") { engine.unloadNow() } }
                Divider()
                Button("Remove…", role: .destructive) { confirmingRemove = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).frame(width: 30)
        case .checking, .unsupported:
            EmptyView()
        }
    }

    @ViewBuilder private var stateDetail: some View {
        switch engine.state {
        case .notInstalled(let note):
            VStack(alignment: .leading, spacing: 6) {
                if let note { Text(note).font(.caption).foregroundStyle(AudifyTheme.signal) }
                Text("One-time install: about 5.5 GB download and disk space. Needs Apple silicon; 16 GB memory recommended. Audify sets everything up itself and you can keep working while it installs.")
                    .font(.caption).foregroundStyle(AudifyTheme.secondary)
            }
        case .installing(let step, let title, let detail, let progress):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Step \(step) of \(VoiceEngine.installStepCount) · \(title)").font(.caption.weight(.semibold))
                    Spacer()
                    if let progress { Text(progress.formatted(.percent.precision(.fractionLength(0)))).font(.caption.monospacedDigit()) }
                }
                if let progress { ProgressView(value: progress) } else { ProgressView().progressViewStyle(.linear) }
                Text(detail).font(.caption2).foregroundStyle(AudifyTheme.secondary).lineLimit(1)
            }
        case .ready:
            HStack(spacing: 18) {
                MetricLabel(title: "Runs on", value: engine.deviceDescription)
                MetricLabel(title: "Disk use", value: ByteCountFormatter.string(fromByteCount: engine.diskBytes, countStyle: .file))
                MetricLabel(title: "Status", value: engine.isRunning ? "Loaded (frees itself after 5 idle minutes)" : "Sleeping until you generate")
            }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(AudifyTheme.coral).textSelection(.enabled)
        case .unsupported(let message):
            Text(message).font(.caption).foregroundStyle(AudifyTheme.secondary)
        case .checking:
            EmptyView()
        }
    }
}

private struct MetricLabel: View {
    let title: String; let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(AudifyTheme.secondary)
            Text(value).font(.caption)
        }
    }
}
