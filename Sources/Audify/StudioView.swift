import SwiftUI

struct StudioWorkspace: View {
    @ObservedObject var store: AppStore
    @State private var advanced = false

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(eyebrow: "Create", title: "Generation studio", detail: "Direct the performance, keep the takes that matter.") {
                HStack(spacing: 9) {
                    StatusPill(text: store.selectedModel.provider)
                    Button("Import script", systemImage: "doc.badge.plus") { store.importScript() }
                    Button("Generate", systemImage: "sparkles") { store.generateTake() }
                        .buttonStyle(PrimaryButtonStyle(color: AudifyTheme.coral))
                        .disabled(store.isGenerating)
                }
            }
            Divider().overlay(AudifyTheme.line)

            HSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        scriptPanel
                        directionPanel
                    }
                    .padding(22)
                }
                .frame(minWidth: 500)

                takePanel
                    .frame(minWidth: 300, idealWidth: 355, maxWidth: 430)
            }
        }
        .background(AudifyTheme.canvas)
    }

    private var scriptPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionHeading(title: "Script", detail: "Write freely or save the current copy as a named section.")
                Spacer()
                if !store.project.sections.isEmpty {
                    Picker("Section", selection: $store.project.selectedSectionID) {
                        Text("Full script").tag(Optional<UUID>.none)
                        ForEach(store.project.sections) { Text($0.title).tag(Optional($0.id)) }
                    }
                    .labelsHidden().frame(width: 150)
                }
                Button("Save section") { store.addScriptSection() }
            }
            TextEditor(text: $store.project.script)
                .font(.system(size: 18, weight: .regular, design: .serif))
                .lineSpacing(5)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 245)
                .background(AudifyTheme.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(AudifyTheme.line))
            HStack {
                Text("\(store.project.script.split(whereSeparator: { $0.isWhitespace }).count) words")
                Spacer()
                Text("⌘↩ Generate")
            }
            .font(.caption2).foregroundStyle(AudifyTheme.secondary)
        }
        .audifyPanel()
    }

    private var directionPanel: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                SectionHeading(title: "Performance direction", detail: "These settings are stored with every take.")
                Spacer()
                Button(advanced ? "Hide advanced" : "Advanced") { advanced.toggle() }
                    .buttonStyle(.link)
            }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Voice").font(.caption).foregroundStyle(AudifyTheme.secondary)
                    Picker("Voice", selection: $store.project.selectedVoiceID) {
                        ForEach(store.voices.filter { !$0.archived }) { Text($0.name).tag(Optional($0.id)) }
                    }.labelsHidden()
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tone").font(.caption).foregroundStyle(AudifyTheme.secondary)
                    Picker("Tone", selection: $store.project.direction.tone) {
                        ForEach(["Natural", "Intimate", "Confident", "Conversational", "Documentary"], id: \.self) { Text($0) }
                    }.labelsHidden()
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Emotion").font(.caption).foregroundStyle(AudifyTheme.secondary)
                    Picker("Emotion", selection: $store.project.direction.emotion) {
                        ForEach(["Neutral", "Warm", "Bright", "Reflective", "Urgent"], id: \.self) { Text($0) }
                    }.labelsHidden().disabled(!store.selectedModel.capability.emotion)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 18) {
                DirectionSlider(label: "Pace", value: $store.project.direction.pace, range: 0.65...1.35)
                DirectionSlider(label: "Energy", value: $store.project.direction.energy, range: 0...1)
                DirectionSlider(label: "Emphasis", value: $store.project.direction.emphasis, range: 0...1)
            }
            if advanced {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Style notes").font(.caption).foregroundStyle(AudifyTheme.secondary)
                    TextField("For example: measured, close-mic delivery with clean pauses", text: $store.project.direction.styleNotes)
                    Text("The selected on-device model supports generation and pace. Emotion and reference conditioning stay unavailable until a compatible model is installed.")
                        .font(.caption).foregroundStyle(AudifyTheme.secondary)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .audifyPanel()
        .animation(.snappy, value: advanced)
    }

    private var takePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionHeading(title: "Takes", detail: store.generationMessage)
                Spacer()
                if store.isGenerating { ProgressView().controlSize(.small) }
                Text("\(store.project.takes.count)").font(.caption.monospacedDigit()).foregroundStyle(AudifyTheme.secondary)
            }
            .padding(18)
            Divider().overlay(AudifyTheme.line)
            if store.project.takes.isEmpty {
                ContentUnavailableView("No takes yet", systemImage: "waveform.badge.plus", description: Text("Your generated performances will stay here with their exact settings."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.project.takes) { take in TakeCard(store: store, take: take) }
                    }.padding(14)
                }
            }
        }
        .background(AudifyTheme.sidebar)
    }
}

private struct DirectionSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(label); Spacer(); Text(value.formatted(.number.precision(.fractionLength(2)))).monospacedDigit() }
                .font(.caption).foregroundStyle(AudifyTheme.secondary)
            Slider(value: $value, in: range)
        }
    }
}

private struct TakeCard: View {
    @ObservedObject var store: AppStore
    let take: TakeRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { store.playTake(take) } label: {
                    Image(systemName: store.playback.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 27, height: 27).background(AudifyTheme.signal.opacity(0.18), in: Circle())
                }.buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 2) {
                    Text(take.name).font(.subheadline.weight(.semibold))
                    Text("\(take.voiceName) · \(take.duration.formatted(.number.precision(.fractionLength(1))))s")
                        .font(.caption2).foregroundStyle(AudifyTheme.secondary)
                }
                Spacer()
                Button { store.favouriteTake(take) } label: { Image(systemName: take.favourite ? "star.fill" : "star") }
                    .buttonStyle(.plain).foregroundStyle(take.favourite ? .yellow : AudifyTheme.secondary)
            }
            MiniWaveform(seed: take.id.hashValue)
            HStack {
                Text(take.createdAt, style: .time).font(.caption2).foregroundStyle(AudifyTheme.secondary)
                Spacer()
                if take.promoted { StatusPill(text: "In editor", color: AudifyTheme.violet) }
                else { Button("Open in editor") { store.promoteToEditor(take); store.section = .editor }.font(.caption) }
            }
        }
        .audifyPanel(padding: 12)
    }
}

struct MiniWaveform: View {
    let seed: Int
    var body: some View {
        Canvas { context, size in
            var path = Path()
            let count = 52
            for index in 0..<count {
                let x = CGFloat(index) / CGFloat(count - 1) * size.width
                let raw = abs(sin(Double(index * 11 + seed % 17)) * cos(Double(index * 3 + 2)))
                let height = max(2, CGFloat(raw) * size.height * 0.8)
                path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
            }
            context.stroke(path, with: .linearGradient(Gradient(colors: [AudifyTheme.signal, AudifyTheme.violet]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)), lineWidth: 1)
        }.frame(height: 30)
    }
}
