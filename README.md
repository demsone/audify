# Audify

Audify is a standalone native macOS voice-generation and audio-editing studio. Version `0.2.0` adds local voice cloning, a real non-destructive wave editor, the manipulation rack and full export options on top of the `0.1.0 Foundation` build. The full product scope is in the [product brief](AUDIFY_BRIEF.md).

## Get the app

Every push builds Audify on a cloud Mac (GitHub Actions, `Build Audify`). Download the `Audify-dmg` artifact from the latest run, open the DMG and drag **Audify** to **Applications**. The DMG is ad-hoc signed, so the first launch needs right-click › Open.

## Clone your own voice

1. **Models › Chatterbox › Install.** One time, about 5.5 GB. Audify downloads a private Python runtime, the Chatterbox engine and its model into `~/Library/Application Support/Audify/Engine`. Nothing is installed system-wide and no Terminal is needed. Remove it from the same card.
2. **Voices › Clone a voice.** Record 15 to 30 seconds with the Mac's microphone (a reading prompt is shown) or import WAV, AIFF, MP3 or M4A. Audify checks the recording, picks the best 12 seconds and asks for permission and source details.
3. **Studio.** Pick the cloned voice, write the script and Generate. Emotion intensity, pauses, steadiness, variation and up to four takes are available; Pace stays off because the model has no pace control.

The engine runs hidden, uses the Apple GPU when it can, frees its memory after 5 idle minutes and stops when Audify quits. On macOS before 15.1, PyTorch can't run the model's final audio step on the GPU, so that step runs on the CPU while the rest stays on the GPU; if the GPU fails at any other step, the engine moves that work to the CPU and carries on. Voice samples never leave the Mac. Chatterbox adds an inaudible watermark to what it generates.

## Editing and export

- Cut, copy, paste, delete, trim, duplicate, markers, fades, ±3 dB, normalize and silence. Every edit replays over the untouched source, with undo, redo and per-edit removal. Edits are saved in the project and reopen exactly.
- Zoom up to 64× with an overview strip. Drag to select, drag an edge to adjust, click to place the playhead. Space plays, Return plays the selection once, Loop repeats it.
- Manipulation rack: pitch, speed, noise gate, de-ess, presence and −16 LUFS loudness, with presets, "Hear before" bypass and voice conversion into a cloned voice. Formant and accent changes are shown as unavailable.
- Export WAV, AIFF, M4A (AAC) or MP3 with sample rate, bit depth or bitrate, mono/stereo, loudness target, a file name template and an optional credits file. MP3 uses the encoder that ships with the voice engine.

## Development

- `swift test` with the full Xcode (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test`).
- `Scripts/create-dmg.sh` builds `build/Audify.app` and `build/Audify-<version>.dmg`.
- `Resources/Engine/engine.json` pins the engine (Python build and checksum, packages, model). The `Voice engine smoke test` workflow installs exactly that on a cloud Mac, clones a voice, generates speech, encodes MP3 and runs voice conversion.

## Release status

Production Developer ID signing and Apple notarization need Diego's Apple signing identity and are not stored in this project. Multi-clip arrangement, volume envelopes and stems remain later slices.
