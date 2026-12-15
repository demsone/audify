import AppKit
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
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    if store.section == .editor { store.undoEdit() } else { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) }
                }.keyboardShortcut("z")
                Button("Redo") {
                    if store.section == .editor { store.redoEdit() } else { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Cut") {
                    if store.section == .editor { store.cutSelection() } else { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                }.keyboardShortcut("x")
                Button("Copy") {
                    if store.section == .editor { store.copySelection() } else { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                }.keyboardShortcut("c")
                Button("Paste") {
                    if store.section == .editor { store.paste() } else { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                }.keyboardShortcut("v")
                Button("Select All") {
                    if store.section == .editor { store.selectAll() } else { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                }.keyboardShortcut("a")
            }
            CommandMenu("Audio") {
                // Space and Return live on the editor's own buttons so they never steal typing in the script.
                Button(store.playback.isPlaying ? "Pause" : "Play") { store.playPause() }
                Button("Play Selection Once") { store.playSelection(loop: false) }
                Button("Loop Selection") { store.playSelection(loop: true) }
                    .keyboardShortcut("l")
                Button("Add Marker") { store.addMarker() }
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
