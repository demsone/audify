import AVFoundation
import SwiftUI

struct HomeWorkspace: View {
    @ObservedObject var store: AppStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                WorkspaceHeader(eyebrow: "Audify", title: "Make the voice feel true", detail: "Start with words. Leave with a performance you can shape.") {
                    Button("New project", systemImage: "plus") { store.newProject() }.buttonStyle(PrimaryButtonStyle(color: AudifyTheme.coral))
                }
                HStack(spacing: 14) {
                    HomeAction(title: "Generate a take", detail: "Open Studio", symbol: "waveform.badge.mic", color: AudifyTheme.coral) { store.section = .studio }
                    HomeAction(title: "Edit audio", detail: "Import or continue", symbol: "waveform", color: AudifyTheme.signal) { store.section = .editor }
                    HomeAction(title: "Choose a voice", detail: "\(store.voices.filter { !$0.archived }.count) ready", symbol: "person.wave.2", color: AudifyTheme.violet) { store.section = .voices }
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading(title: "Current project", detail: store.project.projectURL?.path ?? "Not saved yet")
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(store.project.name).font(.title2.weight(.semibold))
                            Text("\(store.project.takes.count) takes · \(store.project.audioAssets.count) audio items · \(store.project.exportHistory.count) exports")
                                .font(.caption).foregroundStyle(AudifyTheme.secondary)
                        }
                        Spacer()
                        Button("Open") { store.openProject() }
                        Button("Save") { store.saveProject() }.buttonStyle(PrimaryButtonStyle())
                    }
                }.audifyPanel()
            }.padding(28)
        }
    }
}

private struct HomeAction: View {
    let title: String; let detail: String; let symbol: String; let color: Color; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 17) {
                Image(systemName: symbol).font(.system(size: 25, weight: .medium)).foregroundStyle(color)
                Spacer()
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(AudifyTheme.secondary)
            }.frame(maxWidth: .infinity, minHeight: 122, alignment: .leading).audifyPanel()
        }.buttonStyle(.plain)
    }
}

struct VoiceLibraryWorkspace: View {
    @ObservedObject var store: AppStore
    @State private var showingNewVoice = false
    @State private var showingClone = false
    var filteredVoices: [VoiceProfile] {
        store.voices.filter { !$0.archived && (store.searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(store.searchText) || $0.tags.joined().localizedCaseInsensitiveContains(store.searchText)) }
    }
    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(eyebrow: "Library", title: "Voices", detail: "Permission, source, and reference details stay with every voice.") {
                HStack {
                    TextField("Search voices", text: $store.searchText).textFieldStyle(.roundedBorder).frame(width: 210)
                    Button("Add Mac voice…") { showingNewVoice = true }
                    Button("Clone a voice", systemImage: "waveform.badge.plus") { showingClone = true }.buttonStyle(PrimaryButtonStyle(color: AudifyTheme.violet))
                }
            }
            Divider().overlay(AudifyTheme.line)
            if filteredVoices.isEmpty {
                ContentUnavailableView.search(text: store.searchText)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 245), spacing: 12)], spacing: 12) {
                        ForEach(filteredVoices) { voice in VoiceCard(store: store, voice: voice) }
                    }.padding(22)
                }
            }
        }
        .sheet(isPresented: $showingNewVoice) { NewVoiceSheet(store: store) }
        .sheet(isPresented: $showingClone) { CloneVoiceSheet(store: store) }
    }
}

private struct VoiceCard: View {
    @ObservedObject var store: AppStore; let voice: VoiceProfile
    @State private var renaming = false
    @State private var newName = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                ZStack {
                    Circle().fill(LinearGradient(colors: voice.isCloned ? [AudifyTheme.violet, AudifyTheme.coral] : [AudifyTheme.signal, AudifyTheme.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Text(String(voice.name.prefix(1))).font(.headline)
                }.frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(voice.name).font(.headline).lineLimit(1)
                    Text(voice.isCloned ? "Cloned · Chatterbox" : "Mac voice · \(voice.accent)").font(.caption).foregroundStyle(AudifyTheme.secondary)
                }
                Spacer()
                Menu {
                    Button("Rename…") { newName = voice.name; renaming = true }
                    Button("Duplicate") { store.duplicateVoice(voice) }
                    if voice.isCloned { Button("Show recording in Finder") { store.revealVoice(voice) } }
                    Divider()
                    Button("Archive", role: .destructive) { store.archiveVoice(voice) }
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 26)
            }
            if voice.isCloned {
                HStack(spacing: 8) {
                    Button { store.playReference(voice) } label: { Label("Reference", systemImage: "play.circle") }.buttonStyle(.borderless)
                    Spacer()
                    if let analysis = voice.referenceAnalysis { GradePill(grade: analysis.grade) }
                }
                if let issue = voice.referenceAnalysis?.issues.first {
                    Text(issue).font(.caption2).foregroundStyle(AudifyTheme.secondary).lineLimit(2)
                }
                if !store.engine.state.isReady {
                    Label("Install Chatterbox in Models to speak with this voice", systemImage: "arrow.down.circle")
                        .font(.caption2).foregroundStyle(AudifyTheme.coral)
                        .onTapGesture { store.section = .models }
                }
            } else {
                MiniWaveform(seed: voice.id.hashValue)
            }
            HStack {
                StatusPill(text: voice.consent.rawValue, color: AudifyTheme.mint)
                Spacer()
                Button { store.project.selectedVoiceID = voice.id; store.section = .studio } label: { Image(systemName: "arrow.right.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(AudifyTheme.signal).help("Use in Studio")
            }
            Text(voice.sourceNote).font(.caption2).foregroundStyle(AudifyTheme.secondary).lineLimit(2)
        }
        .audifyPanel()
        .alert("Rename voice", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { store.renameVoice(voice, to: newName) }
        }
    }
}

private struct NewVoiceSheet: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var identifier = AVSpeechSynthesisVoice.speechVoices().first?.identifier ?? ""
    @State private var consent: ConsentStatus = .myVoice
    @State private var source = "Voice installed on this Mac"
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Add a voice").font(.title2.bold())
            Text("Only add your own voice, a licensed voice, or one you have permission to use.").foregroundStyle(AudifyTheme.secondary)
            Form {
                TextField("Name", text: $name)
                Picker("Installed Mac voice", selection: $identifier) { ForEach(AVSpeechSynthesisVoice.speechVoices(), id: \.identifier) { Text("\($0.name) · \($0.language)").tag($0.identifier) } }
                Picker("Permission", selection: $consent) { ForEach(ConsentStatus.allCases) { Text($0.rawValue).tag($0) } }
                TextField("Source note", text: $source)
            }.formStyle(.grouped)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Save voice") { let voice = AVSpeechSynthesisVoice(identifier: identifier); store.addSystemVoice(name: name.isEmpty ? (voice?.name ?? "New Voice") : name, identifier: identifier, consent: consent, source: source); dismiss() }.buttonStyle(PrimaryButtonStyle()) }
        }.padding(24).frame(width: 510)
    }
}

struct AudioLibraryWorkspace: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(eyebrow: "Library", title: "Audio", detail: "Generated takes, imports, edits, and exports in one place.") { Button("Import audio", systemImage: "square.and.arrow.down") { store.importAudio() }.buttonStyle(PrimaryButtonStyle()) }
            Divider().overlay(AudifyTheme.line)
            if store.project.audioAssets.isEmpty { ContentUnavailableView("No audio yet", systemImage: "music.note.list", description: Text("Generate a take or import WAV, AIFF, MP3, or M4A audio.")) } else {
                ScrollView { LazyVStack(spacing: 9) { ForEach(store.project.audioAssets) { asset in AudioRow(store: store, asset: asset) } }.padding(22) }
            }
        }
    }
}

private struct AudioRow: View {
    @ObservedObject var store: AppStore; let asset: AudioAsset
    var body: some View {
        HStack(spacing: 15) {
            Button { store.selectAudio(asset); store.playPause() } label: { Image(systemName: "play.fill").frame(width: 34, height: 34).background(AudifyTheme.signal.opacity(0.18), in: Circle()) }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) { Text(asset.name).font(.subheadline.weight(.semibold)); Text("\(asset.duration.formatted(.number.precision(.fractionLength(1)))) sec · \(asset.editOperations.count) edits").font(.caption).foregroundStyle(AudifyTheme.secondary) }.frame(width: 190, alignment: .leading)
            MiniWaveform(seed: asset.id.hashValue).frame(maxWidth: .infinity)
            ForEach(asset.tags.prefix(2), id: \.self) { Text($0).font(.caption2).padding(.horizontal, 7).padding(.vertical, 4).background(AudifyTheme.raised, in: Capsule()) }
            Button("Edit") { store.selectAudio(asset, openEditor: true) }
        }.audifyPanel(padding: 12)
    }
}

struct ProjectsWorkspace: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(eyebrow: "Work", title: "Projects", detail: "Portable project files keep scripts, takes, edit decisions, and exports together.") { HStack { Button("Open…") { store.openProject() }; Button("New project") { store.newProject() }.buttonStyle(PrimaryButtonStyle()) } }
            Divider().overlay(AudifyTheme.line)
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack { Image(systemName: "folder.fill").font(.title2).foregroundStyle(AudifyTheme.signal); VStack(alignment: .leading) { Text(store.project.name).font(.title3.bold()); Text(store.project.projectURL?.path ?? "Save the project to choose its location").font(.caption).foregroundStyle(AudifyTheme.secondary) }; Spacer(); Button("Reveal") { store.revealProject() }; Button("Save") { store.saveProject() }.buttonStyle(PrimaryButtonStyle()) }
                    Divider().overlay(AudifyTheme.line)
                    HStack(spacing: 30) { ProjectMetric(value: store.project.sections.count, label: "Sections"); ProjectMetric(value: store.project.takes.count, label: "Takes"); ProjectMetric(value: store.project.audioAssets.count, label: "Audio"); ProjectMetric(value: store.project.exportHistory.count, label: "Exports") }
                }.audifyPanel()
                Text("Audify autosaves after edits once the project has a location. Imported media is copied into Audify's managed library so original files are never changed.").font(.caption).foregroundStyle(AudifyTheme.secondary)
            }.padding(28)
            Spacer()
        }
    }
}

private struct ProjectMetric: View { let value: Int; let label: String; var body: some View { VStack(alignment: .leading) { Text("\(value)").font(.title2.bold().monospacedDigit()); Text(label).font(.caption).foregroundStyle(AudifyTheme.secondary) } } }

struct ModelsWorkspace: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(eyebrow: "Engine", title: "Models", detail: "Install, inspect, and remove voice engines without managing files by hand.") { EmptyView() }
            Divider().overlay(AudifyTheme.line)
            ScrollView {
                VStack(spacing: 12) {
                    ModelCard(model: .system, selected: !(store.selectedVoice?.isCloned ?? false)) { store.section = .voices }
                    EngineModelCard(engine: store.engine)
                    ModelComingSoon(name: "Vocal Restoration", detail: "Noise removal and vocal enhancement", capabilities: "Enhance · de-ess · room reduction")
                    Text("Audify picks the model from the voice you choose: Mac voices use Apple System Voice, cloned voices use Chatterbox.")
                        .font(.caption).foregroundStyle(AudifyTheme.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(22)
            }
        }
    }
}

private struct ModelCard: View {
    let model: VoiceModel; let selected: Bool; let action: () -> Void
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "cpu.fill").font(.title2).foregroundStyle(AudifyTheme.signal).frame(width: 44, height: 44).background(AudifyTheme.signal.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                HStack { Text(model.name).font(.headline); StatusPill(text: "Built in") }
                Text(model.detail).font(.caption).foregroundStyle(AudifyTheme.secondary)
                Text(model.capability.summary.joined(separator: " · ")).font(.caption2).foregroundStyle(AudifyTheme.violet)
            }
            Spacer()
            if selected { StatusPill(text: "In use", color: AudifyTheme.signal) }
            Button("Mac voices", action: action)
        }.audifyPanel()
    }
}

private struct ModelComingSoon: View { let name: String; let detail: String; let capabilities: String; var body: some View { HStack(spacing: 16) { Image(systemName: "shippingbox").font(.title2).foregroundStyle(AudifyTheme.secondary).frame(width: 44, height: 44).background(AudifyTheme.raised, in: RoundedRectangle(cornerRadius: 10)); VStack(alignment: .leading, spacing: 4) { HStack { Text(name).font(.headline); StatusPill(text: "Provider needed", color: AudifyTheme.secondary) }; Text(detail).font(.caption).foregroundStyle(AudifyTheme.secondary); Text(capabilities).font(.caption2).foregroundStyle(AudifyTheme.secondary) }; Spacer(); Button("Unavailable") {}.disabled(true) }.audifyPanel() } }

struct SettingsWorkspace: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceHeader(eyebrow: "Audify", title: "Settings", detail: "Library storage, consent defaults, and app information.") { EmptyView() }
            Divider().overlay(AudifyTheme.line)
            Form {
                Section("Library") { LabeledContent("Managed storage") { Button("Show in Finder") { store.revealLibrary() } }; Text("Imported audio and generated takes are stored in Audify's Application Support folder.").foregroundStyle(AudifyTheme.secondary) }
                Section("Safety") { Text("Audify only permits your own voice, licensed voices, or voices with documented permission. Consent notes remain attached to voice records.").foregroundStyle(AudifyTheme.secondary) }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development")
                    LabeledContent("Audio engine", value: "Apple AVFoundation")
                    LabeledContent("Voice cloning", value: store.engine.state.isReady ? "Chatterbox \(store.engine.record?.chatterbox ?? "") on \(store.engine.deviceDescription)" : "Not installed")
                }
            }.formStyle(.grouped).padding(12)
        }.background(AudifyTheme.canvas)
    }
}
