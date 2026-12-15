import SwiftUI

struct EditorWorkspace: View {
    @ObservedObject var store: AppStore
    @State private var zoom: Double = 1
    @State private var viewStart: Double = 0

    private var duration: Double { store.timelineDuration }
    private var visibleLength: Double { duration / max(1, zoom) }

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(eyebrow: "Shape", title: "Wave editor", detail: store.activeAudio?.name ?? "Import or generate audio to begin.") {
                HStack(spacing: 8) {
                    Button("Import", systemImage: "square.and.arrow.down") { store.importAudio() }
                    Button("Export selection") { store.exportSelection() }.disabled(!store.selection.isValid)
                    Button("Export master") { store.exportMaster() }.buttonStyle(PrimaryButtonStyle())
                }
            }
            Divider().overlay(AudifyTheme.line)

            if let audio = store.activeAudio {
                VStack(spacing: 14) {
                    transport(audio)
                    VStack(spacing: 8) {
                        zoomBar
                        WaveformEditor(store: store, viewStart: viewStart, visibleLength: visibleLength)
                            .frame(minHeight: 230)
                        WaveformOverview(peaks: store.waveform, duration: duration, viewStart: $viewStart, visibleLength: visibleLength, playhead: store.playback.currentTime, selection: store.selection)
                            .frame(height: 34)
                    }
                    HSplitView {
                        editTools(audio)
                        ManipulationRack(store: store, audio: audio)
                            .frame(minWidth: 360, idealWidth: 420, maxWidth: 500)
                    }
                }
                .padding(22)
                .onChange(of: store.timelineDuration) { _, _ in clampView() }
                .onChange(of: store.playback.currentTime) { _, time in follow(time) }
                .onChange(of: store.project.activeAudioID) { _, _ in zoom = 1; viewStart = 0 }
            } else {
                ContentUnavailableView {
                    Label("The editor is ready", systemImage: "waveform")
                } description: {
                    Text("Import WAV, AIFF, MP3, or M4A audio, or generate a take in Studio.")
                } actions: {
                    Button("Import audio…") { store.importAudio() }.buttonStyle(PrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(AudifyTheme.canvas)
        .sheet(item: $store.exportRequest) { request in ExportSheet(store: store, request: request) }
    }

    // MARK: Zoom

    private var zoomBar: some View {
        HStack(spacing: 8) {
            Button { setZoom(zoom / 2) } label: { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command).disabled(zoom <= 1)
            Text(zoom <= 1 ? "Whole take" : "\(Int(zoom))×").font(.caption.monospacedDigit()).frame(width: 74)
            Button { setZoom(zoom * 2) } label: { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("=", modifiers: .command).disabled(zoom >= 64)
            Button("Fit") { setZoom(1) }.disabled(zoom <= 1)
            Button("Zoom to selection") { zoomToSelection() }.disabled(!store.selection.isValid)
            Spacer()
            if store.isRendering { ProgressView().controlSize(.small); Text("Updating…").font(.caption2).foregroundStyle(AudifyTheme.secondary) }
            Text("Drag to select · drag an edge to adjust · click to place the playhead")
                .font(.caption2).foregroundStyle(AudifyTheme.secondary)
        }
        .buttonStyle(.borderless)
    }

    private func setZoom(_ value: Double) {
        let center = viewStart + visibleLength / 2
        zoom = min(64, max(1, value))
        viewStart = center - visibleLength / 2
        clampView()
    }

    private func zoomToSelection() {
        guard store.selection.isValid, duration > 0 else { return }
        zoom = min(64, max(1, duration / (store.selection.duration * 1.2)))
        viewStart = store.selection.start - store.selection.duration * 0.1
        clampView()
    }

    private func clampView() {
        viewStart = min(max(0, viewStart), max(0, duration - visibleLength))
    }

    private func follow(_ time: Double) {
        guard store.playback.isPlaying, zoom > 1 else { return }
        if time > viewStart + visibleLength * 0.92 || time < viewStart {
            viewStart = time - visibleLength * 0.1
            clampView()
        }
    }

    // MARK: Transport

    private func transport(_ audio: AudioAsset) -> some View {
        HStack(spacing: 13) {
            Button { store.playback.stop(); store.seek(to: 0) } label: { Image(systemName: "backward.end.fill") }.buttonStyle(.plain).help("Back to start")
            Button { store.playPause() } label: {
                Image(systemName: store.playback.isPlaying && !store.playback.isLooping ? "pause.fill" : "play.fill")
                    .frame(width: 34, height: 34).background(AudifyTheme.signal, in: Circle()).foregroundStyle(.white)
            }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).help("Play or pause (Space)")
            Button { store.playback.stop() } label: { Image(systemName: "stop.fill") }.buttonStyle(.plain).help("Stop")
            Divider().frame(height: 24)
            Button("Play selection", systemImage: "play.rectangle") { store.playSelection(loop: false) }
                .keyboardShortcut(.return, modifiers: []).help("Play the selection once (Return)")
            Button("Loop selection", systemImage: store.playback.isLooping ? "repeat.circle.fill" : "repeat.circle") {
                if store.playback.isLooping { store.playback.stop() } else { store.playSelection(loop: true) }
            }
            .foregroundStyle(store.playback.isLooping ? AudifyTheme.violet : .primary)
            .help("Repeat the selection until stopped")
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(preciseTime(store.playback.currentTime)).font(.system(size: 19, weight: .medium, design: .monospaced))
                Text(store.selection.isValid ? "Selection \(preciseTime(store.selection.start)) – \(preciseTime(store.selection.end)) · \(store.selection.duration.formatted(.number.precision(.fractionLength(2)))) s" : "No selection")
                    .font(.caption2).foregroundStyle(AudifyTheme.secondary)
            }
            Divider().frame(height: 28)
            Text(preciseTime(duration)).font(.caption.monospacedDigit()).foregroundStyle(AudifyTheme.secondary)
        }
        .audifyPanel(padding: 12)
    }

    // MARK: Edit tools

    private func editTools(_ audio: AudioAsset) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                SectionHeading(title: "Edits", detail: "Non-destructive: the original recording is never changed.")
                Spacer()
                Button { store.undoEdit() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!store.canUndo).help("Undo (⌘Z)")
                Button { store.redoEdit() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!store.canRedo).help("Redo (⇧⌘Z)")
            }
            ToolRow(title: "Arrange") {
                tool("Cut", "scissors", "Remove the selection and keep a copy (⌘X)") { store.cutSelection() }
                tool("Copy", "doc.on.doc", "Copy the selection (⌘C)") { store.copySelection() }
                tool("Paste", "doc.on.clipboard", "Insert the copy at the playhead, or replace the selection (⌘V)", needsSelection: false) { store.paste() }
                    .disabled(store.clipboardClip == nil)
                tool("Delete", "delete.left", "Remove the selection (Delete)") { store.addEdit(.delete) }
                    .keyboardShortcut(.delete, modifiers: [])
                tool("Trim", "crop", "Keep only the selection") { store.addEdit(.trim) }
                tool("Duplicate", "plus.square.on.square", "Repeat the selection right after itself") { store.addEdit(.duplicate) }
                tool("Marker", "flag", "Mark the playhead position (M)", needsSelection: false) { store.addMarker() }
                    .keyboardShortcut("m", modifiers: [])
            }
            ToolRow(title: "Level") {
                tool("Fade in", "arrow.up.right", "Fade the selection in") { store.addEdit(.fadeIn) }
                tool("Fade out", "arrow.down.right", "Fade the selection out") { store.addEdit(.fadeOut) }
                tool("+3 dB", "speaker.plus", "Make the selection louder") { store.applyGain(decibels: 3) }
                tool("−3 dB", "speaker.minus", "Make the selection quieter") { store.applyGain(decibels: -3) }
                tool("Normalize", "waveform.path.ecg", "Raise the selection's peak to just under full scale") { store.addEdit(.normalize) }
                tool("Silence", "speaker.slash", "Replace the selection with silence") { store.addEdit(.silence) }
            }
            Text("Cuts, pastes and duplicates are smoothed automatically so they don't click.")
                .font(.caption2).foregroundStyle(AudifyTheme.secondary)
            Divider().overlay(AudifyTheme.line)
            if audio.editOperations.isEmpty {
                Text("Drag across the waveform, then choose an edit.").font(.caption).foregroundStyle(AudifyTheme.secondary)
            } else {
                Text("History").font(.caption.weight(.semibold)).foregroundStyle(AudifyTheme.secondary)
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(audio.editOperations.enumerated().reversed()), id: \.element.id) { index, edit in
                            HStack {
                                Text("\(index + 1)").font(.caption2.monospacedDigit()).foregroundStyle(AudifyTheme.secondary).frame(width: 18)
                                Text(edit.summary).font(.caption.weight(.semibold))
                                Spacer()
                                Text(edit.end > edit.start ? "\(preciseTime(edit.start)) – \(preciseTime(edit.end))" : preciseTime(edit.start))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(AudifyTheme.secondary)
                                Button { store.removeEdit(edit) } label: { Image(systemName: "xmark.circle") }
                                    .buttonStyle(.plain).foregroundStyle(AudifyTheme.secondary).help("Remove this edit")
                            }
                        }
                    }
                }.frame(maxHeight: 120)
            }
        }
        .audifyPanel()
        .frame(minWidth: 430)
    }

    private func tool(_ title: String, _ symbol: String, _ help: String, needsSelection: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading) }
            .disabled(needsSelection && !store.selection.isValid)
            .help(help)
    }
}

private struct ToolRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(AudifyTheme.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 6)], spacing: 6) { content() }
        }
    }
}

func preciseTime(_ seconds: Double) -> String {
    let safe = max(0, seconds)
    let minutes = Int(safe) / 60
    return String(format: "%02d:%05.2f", minutes, safe - Double(minutes * 60))
}

// MARK: - Waveform

struct WaveformEditor: View {
    @ObservedObject var store: AppStore
    let viewStart: Double
    let visibleLength: Double

    private enum DragMode { case new(anchor: Double), start, end }
    @State private var mode: DragMode?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14).fill(AudifyTheme.sidebar)
                Canvas { context, size in draw(in: &context, size: size) }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in drag(value, width: size.width) }
                    .onEnded { value in endDrag(value, width: size.width) }
            )
        }
    }

    private func time(at x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return min(store.timelineDuration, max(0, viewStart + Double(x / width) * visibleLength))
    }

    private func x(for time: Double, width: CGFloat) -> CGFloat {
        guard visibleLength > 0 else { return 0 }
        return CGFloat((time - viewStart) / visibleLength) * width
    }

    private func drag(_ value: DragGesture.Value, width: CGFloat) {
        let current = time(at: value.location.x, width: width)
        if mode == nil {
            let startX = x(for: store.selection.start, width: width)
            let endX = x(for: store.selection.end, width: width)
            if store.selection.isValid && abs(value.startLocation.x - endX) <= 7 { mode = .end }
            else if store.selection.isValid && abs(value.startLocation.x - startX) <= 7 { mode = .start }
            else { mode = .new(anchor: time(at: value.startLocation.x, width: width)) }
        }
        switch mode {
        case .new(let anchor)?:
            if abs(value.translation.width) >= 3 {
                store.selection = SelectionRange(start: min(anchor, current), end: max(anchor, current))
            }
        case .start?:
            let end = store.selection.end
            store.selection = SelectionRange(start: min(current, end), end: max(current, end))
            if current > end { mode = .end }
        case .end?:
            let start = store.selection.start
            store.selection = SelectionRange(start: min(current, start), end: max(current, start))
            if current < start { mode = .start }
        case nil: break
        }
    }

    private func endDrag(_ value: DragGesture.Value, width: CGFloat) {
        if case .new? = mode, abs(value.translation.width) < 3 {
            let clicked = time(at: value.location.x, width: width)
            store.selection = SelectionRange(start: clicked, end: clicked)
            store.seek(to: clicked)
        }
        mode = nil
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let top: CGFloat = 30
        let height = size.height - top - 8
        let middle = top + height / 2
        let duration = store.timelineDuration
        guard duration > 0, visibleLength > 0 else { return }

        // Ruler
        let step = Self.tickStep(visibleLength: visibleLength, width: size.width)
        var tick = (viewStart / step).rounded(.down) * step
        var ticks = Path()
        while tick <= viewStart + visibleLength {
            let tx = x(for: tick, width: size.width)
            ticks.move(to: CGPoint(x: tx, y: 18)); ticks.addLine(to: CGPoint(x: tx, y: 26))
            context.draw(Text(Self.rulerLabel(tick, step: step)).font(.system(size: 8, design: .monospaced)).foregroundStyle(AudifyTheme.secondary),
                         at: CGPoint(x: min(size.width - 20, max(20, tx)), y: 9))
            tick += step
        }
        context.stroke(ticks, with: .color(AudifyTheme.line), lineWidth: 1)
        var axis = Path(); axis.move(to: CGPoint(x: 0, y: middle)); axis.addLine(to: CGPoint(x: size.width, y: middle))
        context.stroke(axis, with: .color(AudifyTheme.line), lineWidth: 1)

        // Selection
        if store.selection.isValid {
            let sx = x(for: store.selection.start, width: size.width)
            let ex = x(for: store.selection.end, width: size.width)
            context.fill(Path(CGRect(x: sx, y: top, width: max(1, ex - sx), height: height)), with: .color(AudifyTheme.signal.opacity(0.15)))
            for edge in [sx, ex] {
                context.fill(Path(CGRect(x: edge - 1, y: top, width: 2, height: height)), with: .color(AudifyTheme.signal))
            }
        }

        // Waveform: one bar per pixel column from the high-resolution peak list
        let peaks = store.waveform
        if !peaks.isEmpty {
            var path = Path()
            let columns = max(1, Int(size.width))
            for column in 0..<columns {
                let t0 = viewStart + Double(column) / Double(columns) * visibleLength
                let t1 = viewStart + Double(column + 1) / Double(columns) * visibleLength
                let i0 = max(0, min(peaks.count - 1, Int(t0 / duration * Double(peaks.count))))
                let i1 = max(i0 + 1, min(peaks.count, Int((t1 / duration * Double(peaks.count)).rounded(.up))))
                var peak: Float = 0
                for index in i0..<i1 { peak = max(peak, peaks[index]) }
                let barHeight = max(1, CGFloat(peak) * height * 0.92)
                let cx = CGFloat(column) + 0.5
                path.move(to: CGPoint(x: cx, y: middle - barHeight / 2))
                path.addLine(to: CGPoint(x: cx, y: middle + barHeight / 2))
            }
            context.stroke(path, with: .linearGradient(Gradient(colors: [AudifyTheme.signal.opacity(0.8), AudifyTheme.violet, AudifyTheme.coral.opacity(0.8)]),
                                                       startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)), lineWidth: 1)
        }

        // Markers
        for marker in store.markers where marker >= viewStart && marker <= viewStart + visibleLength {
            let mx = x(for: marker, width: size.width)
            var line = Path(); line.move(to: CGPoint(x: mx, y: top)); line.addLine(to: CGPoint(x: mx, y: top + height))
            context.stroke(line, with: .color(AudifyTheme.mint.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            context.fill(Path(CGRect(x: mx, y: top, width: 8, height: 6)), with: .color(AudifyTheme.mint))
        }

        // Playhead
        let px = x(for: store.playback.currentTime, width: size.width)
        if px >= 0 && px <= size.width {
            context.fill(Path(CGRect(x: px - 0.5, y: top - 4, width: 1, height: height + 4)), with: .color(.white.opacity(0.85)))
        }
    }

    static func tickStep(visibleLength: Double, width: CGFloat) -> Double {
        let target = visibleLength / Double(max(1, width / 70))
        let steps: [Double] = [0.01, 0.02, 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        return steps.first { $0 >= target } ?? 600
    }

    static func rulerLabel(_ seconds: Double, step: Double) -> String {
        let minutes = Int(seconds) / 60
        let rest = seconds - Double(minutes * 60)
        if step < 0.1 { return String(format: "%d:%05.2f", minutes, rest) }
        if step < 1 { return String(format: "%d:%04.1f", minutes, rest) }
        return String(format: "%d:%02d", minutes, Int(rest))
    }
}

/// The whole take in miniature, with the visible part highlighted; drag it to scroll.
struct WaveformOverview: View {
    let peaks: [Float]
    let duration: Double
    @Binding var viewStart: Double
    let visibleLength: Double
    let playhead: Double
    let selection: SelectionRange

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                guard duration > 0 else { return }
                if !peaks.isEmpty {
                    var path = Path()
                    let columns = max(1, Int(size.width / 2))
                    for column in 0..<columns {
                        let i0 = column * peaks.count / columns
                        let i1 = max(i0 + 1, (column + 1) * peaks.count / columns)
                        var peak: Float = 0
                        for index in i0..<min(i1, peaks.count) { peak = max(peak, peaks[index]) }
                        let x = CGFloat(column) * 2 + 1
                        let h = max(1, CGFloat(peak) * size.height * 0.85)
                        path.move(to: CGPoint(x: x, y: (size.height - h) / 2)); path.addLine(to: CGPoint(x: x, y: (size.height + h) / 2))
                    }
                    context.stroke(path, with: .color(AudifyTheme.secondary.opacity(0.6)), lineWidth: 1)
                }
                if selection.isValid {
                    let sx = CGFloat(selection.start / duration) * size.width
                    let width = CGFloat(selection.duration / duration) * size.width
                    context.fill(Path(CGRect(x: sx, y: 0, width: max(1, width), height: size.height)), with: .color(AudifyTheme.signal.opacity(0.18)))
                }
                if visibleLength < duration {
                    let vx = CGFloat(viewStart / duration) * size.width
                    let vw = CGFloat(visibleLength / duration) * size.width
                    let rect = CGRect(x: vx, y: 0.5, width: max(4, vw), height: size.height - 1)
                    context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(AudifyTheme.violet), lineWidth: 1.5)
                }
                let px = CGFloat(playhead / duration) * size.width
                context.fill(Path(CGRect(x: px, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.7)))
            }
            .background(AudifyTheme.sidebar, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard duration > 0, proxy.size.width > 0 else { return }
                let center = Double(value.location.x / proxy.size.width) * duration
                viewStart = min(max(0, center - visibleLength / 2), max(0, duration - visibleLength))
            })
        }
    }
}

struct ManipulationRack: View {
    @ObservedObject var store: AppStore
    let audio: AudioAsset
    @State private var naming = false
    @State private var presetName = ""
    @State private var convertVoiceID: UUID?

    private var effects: Binding<EffectSettings> {
        Binding(get: { store.activeAudio?.effects ?? EffectSettings() }, set: { store.updateEffects($0) })
    }
    private var clonedVoices: [VoiceProfile] { store.voices.filter { $0.isCloned && !$0.archived } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionHeading(title: "Manipulation rack", detail: "Applied after your edits. Reversible: reset or bypass any time.")
                    Spacer()
                    StatusPill(text: "Apple audio processing", color: AudifyTheme.violet)
                }
                HStack(spacing: 6) {
                    Menu("Presets") {
                        ForEach(RackPreset.builtIns) { preset in Button(preset.name) { effects.wrappedValue = preset.settings } }
                        if !store.userPresets.isEmpty {
                            Divider()
                            ForEach(store.userPresets) { preset in Button(preset.name) { effects.wrappedValue = preset.settings } }
                            Menu("Delete preset") { ForEach(store.userPresets) { preset in Button(preset.name, role: .destructive) { store.deletePreset(preset) } } }
                        }
                        Divider()
                        Button("Save current as preset…") { presetName = ""; naming = true }
                    }
                    .fixedSize()
                    Button("Reset") { effects.wrappedValue = EffectSettings() }
                        .disabled(RackProcessor.isNeutral(effects.wrappedValue))
                    Spacer()
                    Toggle("Hear before", isOn: Binding(get: { store.rackBypassed }, set: { store.setRackBypassed($0) }))
                        .toggleStyle(.switch).controlSize(.small)
                        .help("Bypass the rack to compare before and after")
                }

                RackGroup(title: "Voice") {
                    RackSlider(label: "Pitch", value: effects.pitch, range: -12...12, unit: "st", enabled: true)
                    RackSlider(label: "Speed", value: effects.speed, range: 0.7...1.3, unit: "×", enabled: true)
                    RackSlider(label: "Formant", value: effects.formant, range: -1...1, unit: "", enabled: false,
                               unavailable: "No installed process can move formants yet")
                }
                RackGroup(title: "Clean up") {
                    RackSlider(label: "Noise gate", value: effects.noiseRemoval, range: 0...1, unit: "", enabled: true)
                    RackSlider(label: "De-ess", value: effects.deEss, range: 0...1, unit: "", enabled: true)
                    RackSlider(label: "Presence", value: effects.enhancement, range: 0...1, unit: "", enabled: true)
                    Toggle("Match loudness to −16 LUFS", isOn: effects.loudnessMatch).font(.caption)
                }
                if !store.rackReport.steps.isEmpty && !store.rackBypassed {
                    Text("Applied: " + store.rackReport.steps.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(AudifyTheme.secondary)
                }

                RackGroup(title: "Convert voice") {
                    if !store.engine.state.isReady {
                        Text("Re-voice this audio with one of your cloned voices. Install Chatterbox in Models to turn this on.")
                            .font(.caption).foregroundStyle(AudifyTheme.secondary)
                    } else if clonedVoices.isEmpty {
                        Text("Clone a voice in Voices first, then convert any recording into it.")
                            .font(.caption).foregroundStyle(AudifyTheme.secondary)
                    } else {
                        HStack {
                            Picker("Into", selection: $convertVoiceID) {
                                Text("Choose a voice").tag(Optional<UUID>.none)
                                ForEach(clonedVoices) { Text($0.name).tag(Optional($0.id)) }
                            }
                            Button(store.isConverting ? "Converting…" : "Convert") {
                                if let voice = clonedVoices.first(where: { $0.id == convertVoiceID }) { store.convertActiveAudio(to: voice) }
                            }
                            .disabled(convertVoiceID == nil || store.isConverting)
                        }
                        Text("Keeps the words and timing, changes who is speaking. The result is a new item; this one stays as it is.")
                            .font(.caption2).foregroundStyle(AudifyTheme.secondary)
                    }
                    RackUnavailableRow(label: "Accent or language change", reason: "Not supported by any installed model")
                    RackUnavailableRow(label: "Emotion change on existing audio", reason: "Set emotion when generating in Studio")
                }
            }
        }
        .audifyPanel()
        .alert("Save preset", isPresented: $naming) {
            TextField("Name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.saveCurrentAsPreset(named: presetName) }
        }
    }
}

private struct RackGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(AudifyTheme.secondary)
            content()
        }
        .padding(.top, 2)
    }
}

private struct RackUnavailableRow: View {
    let label: String; let reason: String
    var body: some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(AudifyTheme.secondary)
            Spacer()
            Text(reason).font(.caption2).foregroundStyle(AudifyTheme.coral.opacity(0.8))
        }
    }
}

private struct RackSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    let enabled: Bool
    var unavailable: String = "Unavailable"
    var body: some View {
        HStack {
            Text(label).font(.caption).frame(width: 82, alignment: .leading)
            Slider(value: $value, in: range).disabled(!enabled)
            Text(enabled ? value.formatted(.number.precision(.fractionLength(unit == "st" ? 1 : 2))) + (unit.isEmpty ? "" : " " + unit) : "Off")
                .font(.caption2.monospacedDigit()).foregroundStyle(enabled ? AudifyTheme.secondary : AudifyTheme.coral.opacity(0.8))
                .frame(width: 56, alignment: .trailing)
        }
        .help(enabled ? label : unavailable)
    }
}

// MARK: - Export

struct ExportSheet: View {
    @ObservedObject var store: AppStore
    let request: ExportRequest
    @State private var options = ExportOptions.load()
    @Environment(\.dismiss) private var dismiss

    private var mp3Unavailable: Bool { options.format == .mp3 && !store.engine.state.isReady }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(request.selection == nil ? "Export master" : "Export selection").font(.title2.bold())
            Form {
                Picker("Format", selection: $options.format) { ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) } }
                if mp3Unavailable {
                    Text("MP3 uses the encoder that comes with the voice engine. Install Chatterbox in Models, or pick another format.")
                        .font(.caption).foregroundStyle(AudifyTheme.coral)
                }
                Picker("Sample rate", selection: $options.sampleRate) {
                    Text("Keep original").tag(Optional<Double>.none)
                    Text("44.1 kHz").tag(Optional(44_100.0))
                    Text("48 kHz").tag(Optional(48_000.0))
                    Text("24 kHz").tag(Optional(24_000.0))
                }
                if options.format.isLossless {
                    Picker("Bit depth", selection: $options.bitDepth) { Text("16-bit").tag(16); Text("24-bit").tag(24) }
                } else {
                    Picker("Quality", selection: $options.bitRate) { Text("128 kbps").tag(128); Text("192 kbps").tag(192); Text("256 kbps").tag(256); Text("320 kbps").tag(320) }
                }
                Picker("Channels", selection: $options.channels) {
                    Text("Keep original").tag(Optional<Int>.none); Text("Mono").tag(Optional(1)); Text("Stereo").tag(Optional(2))
                }
                Picker("Loudness", selection: $options.loudness) {
                    Text("Leave as is").tag(Optional<Double>.none)
                    Text("−14 LUFS (streaming)").tag(Optional(-14.0))
                    Text("−16 LUFS (podcast)").tag(Optional(-16.0))
                    Text("−23 LUFS (broadcast)").tag(Optional(-23.0))
                }
                TextField("File name", text: $options.template)
                Text("Use {project}, {item}, {part} and {date}. Example: \(options.fileName(project: store.project.name, item: store.activeAudio?.name ?? "Take", isSelection: request.selection != nil))")
                    .font(.caption2).foregroundStyle(AudifyTheme.secondary)
                Toggle("Save a credits file with voice, permission and source", isOn: $options.includeCredits)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") {
                    options.save()
                    dismiss()
                    let chosen = options
                    DispatchQueue.main.async { store.performExport(request, options: chosen) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(mp3Unavailable)
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}
