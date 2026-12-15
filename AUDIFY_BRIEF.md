# Audify — Product & Build Brief

**Status:** Ready for native macOS build handoff  
**Working folder:** `/Volumes/TresEstrellas/Studio/Personal Work/Projects/Apps/Audify`  
**Product:** A standalone AI voice-generation and audio-editing studio for macOS  
**Reference standard:** ElevenLabs is the capability and experience benchmark; Audify is its own app, library, projects, models, and audio workflow.

## Product promise

Audify lets a creator generate a voice performance, shape it with precise controls, edit the resulting WAV directly, and keep every voice, model, recording, and export organised in reusable libraries. It must feel like a confident creative desktop studio, not a developer tool or a browser dashboard.

The first release installs like a real Mac app: drag Audify from a signed/notarized DMG into Applications, launch it from Finder or Spotlight, and use the complete studio without opening Terminal.

## Who it is for

Creators who need a controllable voice studio for narration, character voices, dialogue, drafts, sound design, and voice transformation. They need speed for exploration, but also the confidence to make detailed final edits.

## Core principles

- **Native Mac experience.** Build as a proper macOS desktop app with a clean window, keyboard shortcuts, standard file pickers, Finder reveal, autosave, and a DMG installer. No terminal steps in the normal workflow.
- **ElevenLabs-level capability.** Treat the quality bar and controls of ElevenLabs as the source of truth for the product ambition: voice design, generation, direction, transformations, history, projects, and dependable exports. Do not clone its brand or rely on its UI.
- **Full control without clutter.** Start with the essential generation controls visible. Put advanced controls in clear grouped panels, with presets and reset-to-default actions.
- **Audio is editable, not disposable.** Every generated or imported recording can become a timeline edit: cut, split, trim, reorder, silence, fade, gain, crossfade, loop selection, and export.
- **Libraries are first-class.** Voices, recordings, projects, prompts, presets, and generated takes can be saved, searched, tagged, previewed, and reused.
- **Model independence.** Audify uses a model-provider layer so supported text-to-speech, voice-cloning, voice-conversion, enhancement, and manipulation models can be added or swapped without redesigning the studio.

## Main workspace

### 1. Studio

The primary creation workspace combines script, voice selection, direction, controls, and take history.

Required capabilities:

- Write, paste, import, and save scripts.
- Divide a script into named sections and generate only the selected section when needed.
- Choose a saved voice or create a new voice from reference material.
- Set delivery direction: tone, pace, emotion, energy, emphasis, pauses, pronunciation, and style notes.
- Generate several takes; audition, compare, favourite, name, and promote the best take into the project.
- Show generation state, estimated queue/progress where available, the selected model, and any fallback or warning in plain language.
- Keep full take history with the exact script, settings, voice, model, and creation time required to reproduce it.

### 2. Voice library

One durable place for all voices and their reference material.

Required capabilities:

- Create, rename, duplicate, archive, tag, and group voices in folders/libraries.
- Import reference audio (WAV, AIFF, MP3, M4A) through a standard macOS file picker.
- Store a preview, description, language/accent, notes, consent/source metadata, and preferred model per voice.
- Support model-backed voice cloning or reference conditioning where the selected model supports it.
- Offer voice preview text and A/B comparison between voices or settings.
- Clearly flag when a voice is incomplete, unavailable, or needs a better reference recording.

### 3. Wave editor

Audify includes a real, focused WAV editor for generated and imported audio. It should be simple to understand but precise enough for final cleanup.

Required timeline behavior:

- Open a generated take or import an audio file directly into the editor.
- Display a zoomable waveform, time ruler, playhead, selection range, markers, and current timecode.
- Click-drag to select any range; selection may be adjusted from either edge.
- Spacebar plays/pauses. Enter or a visible action plays the selected range once. A loop action repeats the selected range until stopped.
- Selection actions: split at playhead, cut, copy, paste, delete, trim outside selection, duplicate, silence, fade in/out, gain, normalize, and crossfade adjoining clips.
- Non-destructive edits: source audio is preserved; undo/redo is reliable; a project can reopen exactly where it was left.
- Multi-clip arrangement: move and reorder clips on a timeline, with snap and simple volume envelopes.
- Export the selected region, a single clip, or the final mix.

### 4. Manipulation rack

This is the creative control surface for an audio selection, clip, or whole take.

Required controls, expressed through whichever underlying model/process supports them:

- Voice conversion / voice-to-voice transformation.
- Pitch, formant, cadence, speed, timing, and intensity.
- Emotion and delivery variation.
- Accent or language conversion where supported by the model.
- Age/character styling only as a clearly labelled creative transformation, never presented as identity verification.
- Noise removal, de-essing, loudness matching, vocal enhancement, and room/background reduction.
- Presets, parameter automation where practical, before/after auditioning, and a reversible effect chain.
- The UI must display what model/process is being used and which controls it genuinely supports. Unsupported controls stay unavailable rather than pretending to work.

### 5. Projects and libraries

- Projects hold scripts, edit timelines, generated takes, selected voices, exports, and version history.
- Libraries hold reusable assets: Voices, Audio, Scripts, Prompts, Effects/Presets, and Exports.
- Search, tags, favourites, folders, quick preview, duplicate, move, and archive across all libraries.
- Save automatically, provide explicit Save and Save As, and make project location visible in Finder.
- Keep a project-local copy/reference strategy so moving a project does not quietly break media links.

### 6. Import and export

Import:

- WAV, AIFF, MP3, M4A audio.
- TXT, Markdown, and simple subtitle/script formats for scripts where practical.
- Drag-and-drop into the appropriate library or project.

Export:

- WAV (lossless master), AIFF, MP3, and M4A/AAC.
- Sample rate, bit depth, mono/stereo, loudness target, filename template, metadata, and export destination.
- Export selection, clip, stems where relevant, or full timeline mix.
- Reveal completed exports in Finder.

## Information architecture

Primary navigation:

1. Home / Recent
2. Studio
3. Editor
4. Voices
5. Audio Library
6. Projects
7. Models
8. Settings

The Studio is the default creative home. The Editor opens in context for the active take rather than feeling like a disconnected utility.

## Native macOS delivery

- Use a native macOS application architecture (Swift/SwiftUI preferred) with Apple audio frameworks for playback, waveform handling, editing, and export where appropriate.
- Package all supporting model services so they start invisibly with the app or are managed through the app UI. The user must not need to start a server or type commands.
- Provide a signed/notarized DMG installer for the release build, with a clear Applications shortcut and launchable `/Applications/Audify.app`.
- Include a simple in-app model manager: installed/available state, disk use, download/import/remove controls, compatibility notes, and progress. Do not require manual filesystem management.
- Keep model assets and generated audio in app-managed locations, while letting users choose library/project/export folders in the UI.

## Safety and consent

- A voice can only be added for the user's own voice, a licensed voice, or a voice with documented permission.
- Make voice source/consent notes available when creating or importing a voice.
- Never make deceptive impersonation a default workflow. Provide clear naming, source, and export metadata options.

## First release milestones

1. **Native app foundation** — polished macOS shell, projects, autosave, Finder integration, DMG packaging path.
2. **Generation studio** — script, saved voices, model selection, direction controls, takes, playback, history.
3. **Libraries and asset flow** — voices, audio, folders, tags, search, import, save, export.
4. **Wave editor** — waveform selection, play once/loop selection, edit actions, non-destructive timeline, undo/redo.
5. **Manipulation rack** — model capability layer, supported voice transformations, enhancement, presets, compare/apply.
6. **Release proof** — real generation, imported WAV edit, looped selection, exported master, reopen/save test, clean install from DMG.

## Acceptance checks

- A user can install Audify by opening the DMG and dragging it to Applications.
- A user can create/open a project, write a script, choose a saved voice, generate multiple takes, and keep the preferred take.
- A user can import a WAV, select a region, play it once, loop it, cut/split/trim it, save the project, reopen it, and export the result.
- A user can create libraries for voices and audio, search them, and reuse those assets in a new project.
- Controls accurately reflect the selected model's capabilities and never imply unavailable transformations.
- No normal task requires Terminal, manual server startup, or manual file-path editing.

## Build handoff

Start in `/Volumes/TresEstrellas/Studio/Personal Work/Projects/Apps/Audify`. Treat this brief and the Audify MiManagement board as the source of truth. Build in vertical slices, verify each one in the running macOS app, and keep the board cards current. Do not substitute a browser-only UI or terminal-led workflow for the native macOS product described here.
