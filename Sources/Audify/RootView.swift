import SwiftUI

struct RootView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        NavigationSplitView {
            Sidebar(store: store)
                .navigationSplitViewColumnWidth(min: 184, ideal: 206, max: 230)
        } detail: {
            ZStack(alignment: .top) {
                AudifyTheme.canvas.ignoresSafeArea()
                workspace
                if let toast = store.toastMessage {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(AudifyTheme.line))
                        .padding(.top, 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: store.toastMessage)
            .alert("Audify", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
                Button("OK", role: .cancel) { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "")
            }
            .onChange(of: store.project) { _, _ in store.scheduleAutosave() }
        }
        .tint(AudifyTheme.signal)
    }

    @ViewBuilder private var workspace: some View {
        switch store.section {
        case .home: HomeWorkspace(store: store)
        case .studio: StudioWorkspace(store: store)
        case .editor: EditorWorkspace(store: store)
        case .voices: VoiceLibraryWorkspace(store: store)
        case .audio: AudioLibraryWorkspace(store: store)
        case .projects: ProjectsWorkspace(store: store)
        case .models: ModelsWorkspace(store: store)
        case .settings: SettingsWorkspace(store: store)
        }
    }
}

private struct Sidebar: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(LinearGradient(colors: [AudifyTheme.signal, AudifyTheme.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "waveform").font(.system(size: 15, weight: .bold))
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("AUDIFY").font(.system(size: 14, weight: .black, design: .rounded)).tracking(1.3)
                    Text("VOICE STUDIO").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(AudifyTheme.secondary).tracking(1.1)
                }
                Spacer()
            }
            .padding(.horizontal, 13).padding(.top, 15).padding(.bottom, 17)

            List(WorkspaceSection.allCases, selection: $store.section) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.symbol).frame(width: 18)
                    Text(item.rawValue).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                }
                    .font(.system(size: 13, weight: store.section == item ? .semibold : .regular))
                    .contentShape(Rectangle())
                    .tag(item)
            }
            .scrollContentBackground(.hidden)
            .listStyle(.sidebar)

            VStack(alignment: .leading, spacing: 10) {
                Divider().overlay(AudifyTheme.line)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.project.name).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(store.project.projectURL == nil ? "Not saved yet" : "Autosaved")
                            .font(.caption2).foregroundStyle(AudifyTheme.secondary)
                    }
                    Spacer()
                    Menu {
                        Button("Save") { store.saveProject() }
                        Button("Save As…") { store.saveProjectAs() }
                        Button("Reveal in Finder") { store.revealProject() }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                }
            }
            .padding(13)
        }
        .background(AudifyTheme.sidebar)
    }
}

struct WorkspaceHeader<Trailing: View>: View {
    let eyebrow: String
    let title: String
    let detail: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(eyebrow.uppercased()).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.5).foregroundStyle(AudifyTheme.signal)
                Text(title).font(.system(size: 27, weight: .bold, design: .rounded))
                Text(detail).font(.subheadline).foregroundStyle(AudifyTheme.secondary)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 28).padding(.top, 25).padding(.bottom, 18)
    }
}
