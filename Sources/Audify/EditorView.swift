import SwiftUI

struct EditorWorkspace: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(eyebrow: "Shape", title: "Wave editor", detail: store.activeAudio?.name ?? "Import or generate audio to begin.") {
                HStack(spacing: 8) {
                    Button("Import", systemImage: "square.and.arrow.down") { store.importAudio() }
                    Button("Export selection") { store.exportSelection() }
                    Button("Export master") { store.exportMaster() }.buttonStyle(PrimaryButtonStyle())
                }
            }
            Divider().overlay(AudifyTheme.line)

            if let audio = store.activeAudio {
                VStack(spacing: 16) {
                    transport(audio)
                    WaveformEditor(store: store, audio: audio)
                    HSplitView {
                        editTools(audio)
                        ManipulationRack(store: store, audio: audio)
                            .frame(minWidth: 360, idealWidth: 420, maxWidth: 500)
                    }
                }
                .padding(22)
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
    }

    private func transport(_ audio: AudioAsset) -> some View {
        HStack(spacing: 13) {
            Button { store.playback.stop() } label: { Image(systemName: "stop.fill") }.buttonStyle(.plain)
            Button { store.playPause() } label: {
                Image(systemName: store.playback.isPlaying && !store.playback.isLooping ? "pause.fill" : "play.fill")
                    .frame(width: 34, height: 34).background(AudifyTheme.signal, in: Circle()).foregroundStyle(.white)
            }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
            Divider().frame(height: 24)
            Button("Play selection", systemImage: "play.rectangle") { store.playSelection(loop: false) }
                .keyboardShortcut(.return, modifiers: [])
            Button("Loop selection", systemImage: store.playback.isLooping ? "repeat.circle.fill" : "repeat.circle") { store.playSelection(loop: true) }
                .foregroundStyle(store.playback.isLooping ? AudifyTheme.violet : .primary)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(timecode(store.playback.currentTime)).font(.system(size: 19, weight: .medium, design: .monospaced))
                Text("Selection \(timecode(store.selection.start)) — \(timecode(store.selection.end))")
                    .font(.caption2).foregroundStyle(AudifyTheme.secondary)
            }
            Divider().frame(height: 28)
            Text("\(audio.duration.formatted(.number.precision(.fractionLength(2))))s")
                .font(.caption.monospacedDigit()).foregroundStyle(AudifyTheme.secondary)
        }
        .audifyPanel(padding: 12)
    }

    private func editTools(_ audio: AudioAsset) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                SectionHeading(title: "Non-destructive edits", detail: "Every action stays reversible and the source is preserved.")
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward") { store.undoEdit() }
                    .disabled(audio.editOperations.isEmpty)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 105))], spacing: 8) {
                ForEach(EditKind.allCases) { kind in
                    Button { store.addEdit(kind, amount: kind == .gain ? 1.2 : 1) } label: {
                        Text(kind.rawValue).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Divider().overlay(AudifyTheme.line)
            if audio.editOperations.isEmpty {
                Text("Drag across the waveform, then choose an edit.")
                    .font(.caption).foregroundStyle(AudifyTheme.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(audio.editOperations.reversed()) { edit in
                            HStack {
                                Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(AudifyTheme.violet)
                                Text(edit.kind.rawValue).font(.caption.weight(.semibold))
                                Spacer()
                                Text("\(timecode(edit.start))–\(timecode(edit.end))").font(.caption2.monospacedDigit()).foregroundStyle(AudifyTheme.secondary)
                            }
                        }
                    }
                }.frame(maxHeight: 100)
            }
        }
        .audifyPanel()
        .frame(minWidth: 430)
    }

    private func timecode(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        let remaining = seconds - Double(minutes * 60)
        return String(format: "%02d:%05.2f", minutes, remaining)
    }
}

struct WaveformEditor: View {
    @ObservedObject var store: AppStore
    let audio: AudioAsset
    @State private var dragStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 14).fill(AudifyTheme.sidebar)
                    ruler(size: proxy.size)
                    waveform(size: proxy.size)
                    selectionOverlay(size: proxy.size)
                    playhead(size: proxy.size)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let point = min(max(0, value.location.x / proxy.size.width), 1)
                        let seconds = Double(point) * audio.duration
                        if dragStart == nil { dragStart = seconds }
                        store.selection = SelectionRange(start: min(dragStart ?? seconds, seconds), end: max(dragStart ?? seconds, seconds))
                    }
                    .onEnded { _ in dragStart = nil })
            }
            .frame(minHeight: 245)
            HStack {
                Text("0:00")
                Spacer()
                Text("Drag to select · adjust by dragging again")
                Spacer()
                Text(timecode(audio.duration))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(AudifyTheme.secondary)
            .padding(.horizontal, 4).padding(.top, 7)
        }
    }

    private func waveform(size: CGSize) -> some View {
        Canvas { context, size in
            var path = Path()
            let values = store.waveform.isEmpty ? Array(repeating: Float(0.08), count: 120) : store.waveform
            for (index, sample) in values.enumerated() {
                let x = CGFloat(index) / CGFloat(max(1, values.count - 1)) * size.width
                let height = max(1, CGFloat(sample) * (size.height - 46) * 0.88)
                path.move(to: CGPoint(x: x, y: size.height / 2 - height / 2 + 12))
                path.addLine(to: CGPoint(x: x, y: size.height / 2 + height / 2 + 12))
            }
            context.stroke(path, with: .linearGradient(Gradient(colors: [AudifyTheme.signal.opacity(0.75), AudifyTheme.violet, AudifyTheme.coral.opacity(0.75)]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)), lineWidth: 1)
        }
    }

    private func ruler(size: CGSize) -> some View {
        Canvas { context, size in
            var path = Path()
            for index in 0...10 {
                let x = CGFloat(index) / 10 * size.width
                path.move(to: CGPoint(x: x, y: 19))
                path.addLine(to: CGPoint(x: x, y: index.isMultiple(of: 5) ? 30 : 25))
                context.draw(Text(timecode(audio.duration * Double(index) / 10)).font(.system(size: 8, design: .monospaced)).foregroundStyle(AudifyTheme.secondary), at: CGPoint(x: min(size.width - 18, max(18, x)), y: 10))
            }
            context.stroke(path, with: .color(AudifyTheme.line), lineWidth: 1)
        }
    }

    private func selectionOverlay(size: CGSize) -> some View {
        let start = audio.duration > 0 ? store.selection.start / audio.duration : 0
        let width = audio.duration > 0 ? store.selection.duration / audio.duration : 0
        return Rectangle()
            .fill(AudifyTheme.signal.opacity(0.13))
            .overlay(alignment: .leading) { Rectangle().fill(AudifyTheme.signal).frame(width: 2) }
            .overlay(alignment: .trailing) { Rectangle().fill(AudifyTheme.signal).frame(width: 2) }
            .frame(width: max(0, size.width * width), height: size.height)
            .offset(x: size.width * start)
            .allowsHitTesting(false)
    }

    private func playhead(size: CGSize) -> some View {
        let x = audio.duration > 0 ? size.width * store.playback.currentTime / audio.duration : 0
        return Rectangle().fill(Color.white.opacity(0.78)).frame(width: 1).offset(x: x).allowsHitTesting(false)
    }

    private func timecode(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

struct ManipulationRack: View {
    @ObservedObject var store: AppStore
    let audio: AudioAsset

    private var effects: Binding<EffectSettings> {
        Binding(get: { store.activeAudio?.effects ?? EffectSettings() }, set: { store.updateEffects($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionHeading(title: "Manipulation rack", detail: "Controls reflect the selected model honestly.")
                Spacer()
                StatusPill(text: store.selectedModel.name, color: AudifyTheme.violet)
            }
            HStack {
                preset("Clean") { effects.wrappedValue = EffectSettings(noiseRemoval: 0.35, deEss: 0.2, enhancement: 0.25, loudnessMatch: true) }
                preset("Presence") { effects.wrappedValue = EffectSettings(intensity: 0.62, deEss: 0.15, enhancement: 0.55, loudnessMatch: true) }
                preset("Reset") { effects.wrappedValue = EffectSettings() }
            }
            RackSlider(label: "Speed", value: effects.speed, range: 0.7...1.3, enabled: store.selectedModel.capability.cadence)
            RackSlider(label: "Pitch", value: effects.pitch, range: -12...12, enabled: store.selectedModel.capability.pitch)
            RackSlider(label: "Formant", value: effects.formant, range: -1...1, enabled: store.selectedModel.capability.formant)
            RackSlider(label: "Noise removal", value: effects.noiseRemoval, range: 0...1, enabled: store.selectedModel.capability.enhancement)
            RackSlider(label: "Enhancement", value: effects.enhancement, range: 0...1, enabled: store.selectedModel.capability.enhancement)
            Divider().overlay(AudifyTheme.line)
            HStack {
                Button("Before") { store.playPause() }
                Button("After") { store.playPause() }.disabled(!store.selectedModel.capability.enhancement)
                Spacer()
                Button("Apply as edit") { store.addEdit(.gain, amount: effects.wrappedValue.intensity + 0.5) }
            }
            Text("Pitch, formant, conversion, and enhancement are unavailable with Apple System Voice. Install a compatible model in Models to enable them.")
                .font(.caption2).foregroundStyle(AudifyTheme.secondary)
        }
        .audifyPanel()
    }

    private func preset(_ name: String, action: @escaping () -> Void) -> some View {
        Button(name, action: action).buttonStyle(.bordered)
    }
}

private struct RackSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let enabled: Bool
    var body: some View {
        HStack {
            Text(label).font(.caption).frame(width: 92, alignment: .leading)
            Slider(value: $value, in: range).disabled(!enabled)
            Text(enabled ? value.formatted(.number.precision(.fractionLength(2))) : "Unavailable")
                .font(.caption2.monospacedDigit()).foregroundStyle(enabled ? AudifyTheme.secondary : AudifyTheme.coral.opacity(0.8)).frame(width: 70, alignment: .trailing)
        }
    }
}
