# Audify

Audify is a standalone native macOS voice-generation and audio-editing studio. The current `0.1.0 Foundation` build is the first verified vertical slice of the full [product brief](AUDIFY_BRIEF.md).

## Open Audify

For the normal Mac workflow, open `build/Audify-0.1.0.dmg`, drag **Audify** to **Applications**, and launch it from Finder or Spotlight.

During development, double-click **Launch Audify.command**. The first run compiles the native app and may take a minute; later launches open the built app directly. `command.launcher` is the equivalent self-contained launcher at the project top level.

## Working in the foundation build

- Create, save, reopen, and reveal portable `.audifyproject` files.
- Write or import a script, choose an installed Mac voice, set direction, and generate local takes.
- Keep take history with the script, voice, model, settings, and time.
- Save voices with consent and source details.
- Import WAV, AIFF, MP3, or M4A audio into the managed library.
- Drag across the waveform and play the selection once with Return or loop it until stopped.
- Add reversible split, cut, trim, silence, fade, gain, normalize, and crossfade decisions.
- Export a WAV/AIFF master or selected region and reveal it in Finder.
- See unavailable model controls disabled rather than represented as working.

## Release status

The test DMG is ad-hoc signed for local installation. Production Developer ID signing and Apple notarization require Diego's Apple signing identity and notarization credentials and are intentionally not stored in this project.

Model-backed cloning, voice conversion, enhancement, rendered multi-clip edits, MP3/M4A encoding, and production signing/notarization remain later release slices. The UI labels unsupported capabilities honestly.

## Build verification

The build scripts select the full Xcode installation explicitly because this Mac's standalone Command Line Tools SDK and compiler are out of sync. Run tests with:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test
```
