import SwiftUI

@main
struct AudifyApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .frame(minWidth: 1120, minHeight: 720)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project") { store.newProject() }
                    .keyboardShortcut("n")
                Button("Open Project…") { store.openProject() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { store.saveProject() }
                    .keyboardShortcut("s")
                Button("Save As…") { store.saveProjectAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandMenu("Audio") {
                Button(store.playback.isPlaying ? "Pause" : "Play") { store.playPause() }
                    .keyboardShortcut(.space, modifiers: [])
                Button("Play Selection Once") { store.playSelection(loop: false) }
                    .keyboardShortcut(.return, modifiers: [])
                Button("Loop Selection") { store.playSelection(loop: true) }
                    .keyboardShortcut("l")
                Divider()
                Button("Import Audio…") { store.importAudio() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Export Master…") { store.exportMaster() }
                    .keyboardShortcut("e")
            }
        }
        Settings {
            SettingsWorkspace(store: store)
                .frame(width: 620, height: 440)
                .preferredColorScheme(.dark)
        }
    }
}
