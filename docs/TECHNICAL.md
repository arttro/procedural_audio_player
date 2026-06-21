# Procedural Audio Player — Technical Documentation

A Flutter desktop application (primary target: **Windows**) that generates
non-repeating ambient soundscapes by layering and procedurally sequencing audio
clips. This document covers the architecture, the playback engine, the pack file
format, the file-association mechanism, and how to build.

---

## 1. Tech stack

| Concern | Choice |
|---|---|
| UI / runtime | Flutter 3.44+ (Dart SDK `^3.12.2`) |
| Audio playback | [`audioplayers`](https://pub.dev/packages/audioplayers) `^6.1.0` (one `AudioPlayer` per layer) |
| File / folder picking | [`file_picker`](https://pub.dev/packages/file_picker) `^8.3.7` |
| Pack (de)compression | [`archive`](https://pub.dev/packages/archive) `^3.6.1` (ZIP) |
| App-data paths | [`path_provider`](https://pub.dev/packages/path_provider) `^2.1.5` |
| Path manipulation | [`path`](https://pub.dev/packages/path) `^1.9.1` |
| State management | Plain `ChangeNotifier` + `ListenableBuilder` (no external state lib) |

State is intentionally simple: `ChangeNotifier` models with `ListenableBuilder`
in the widget tree. There is no Provider/Riverpod/Bloc dependency.

---

## 2. Source layout

```
lib/
├── main.dart              App entry point; arg parsing; file-association bootstrap
├── app_settings.dart      AppSettings (ChangeNotifier) + JSON (de)serialization
├── app_theme.dart         Accent colors + ThemeData builder
├── audio_layer.dart       AudioLayer — the procedural playback engine (one per layer)
├── player_controller.dart PlayerController — owns the list of layers
├── pack_format.dart       Export/import of .prcdrlaudio packs (ZIP + manifest)
├── file_association.dart   Launch-arg parsing + Windows file-type registration
├── home_page.dart         Main UI: tabs, layer cards, visualizer, control bars
└── settings_page.dart     Settings UI

windows/runner/            Native Win32 host
├── main.cpp               wWinMain; forwards argv to the Dart entrypoint
└── utils.cpp              GetCommandLineArguments() (skips argv[0])

docs/
├── USER_MANUAL.md
├── TECHNICAL.md           (this file)
└── screenshots/
```

---

## 3. Architecture overview

```
                       ┌─────────────────────┐
                       │     AppSettings     │  ChangeNotifier
                       │  (fades, random,    │  master volume, theme,
                       │   pauses, visual)   │  visualizer params
                       └──────────┬──────────┘
                                  │ listened to by
                                  ▼
   main.dart ──► HomePage ──► PlayerController ──► [ AudioLayer, AudioLayer, … ]
                    │              (ChangeNotifier)        │ each owns one
                    │                                      ▼  audioplayers.AudioPlayer
                    │                              shuffled queue + fade/seek/pause timers
                    │
                    ├─ _LayersTab     → _LayerCard per layer (play/pause/skip/volume/files)
                    ├─ _PreviewTab    → CustomPaint visualizer driven by layer state
                    ├─ _MasterVolume  → AppSettings.masterVolume
                    └─ _BottomBar     → play-all / randomize / reshuffle / settings / viz
```

**Ownership & change propagation**

- `AppSettings` is created in `main.dart` and passed down. Both `PlayerController`
  and each `AudioLayer` hold a reference; layers read live values from it on every
  clip (so settings changes take effect on the next clip without restart).
- `PlayerController` owns the `List<AudioLayer>`, subscribes to each layer, and
  re-broadcasts via its own `notifyListeners()` so the UI rebuilds.
- The UI is wrapped in `ListenableBuilder`s keyed on the controller, individual
  layers, and settings — so each piece rebuilds only on relevant changes.

---

## 4. The playback engine (`audio_layer.dart`)

Each `AudioLayer` wraps a single `audioplayers.AudioPlayer` and implements the
procedural sequencing for one voice.

### 4.1 Queue model
- `_filePaths` — the layer's full pool of clips.
- `_buildShuffledQueue()` copies and shuffles the pool into `_shuffledQueue`,
  resetting `_queueIndex = 0`.
- `_advanceQueue()` increments the index, rebuilding (re-shuffling) the queue when
  it runs off the end. This gives a "shuffle-bag" feel: every clip plays once per
  cycle before any repeats.

### 4.2 Clip lifecycle
`_playCurrentClip()` is the core:
1. Cancels outstanding timers and bumps a monotonic `_playToken`.
2. Subscribes to `onDurationChanged` **before** calling `play()` so the duration
   event is never missed.
3. Plays the clip, then `_fadeIn()`.
4. When duration arrives, `_scheduleEnd()` decides when/how the clip ends.

`_scheduleEnd()` honors the global randomize flag:
- **Randomize on:** seeks to a random start (`maxStartFraction`) and plays a
  random slice (`minPlayFraction`..`maxPlayFraction` of the remainder).
- A fade-out timer is scheduled `fadeOutMs` before the chosen end; if no fade is
  needed but the slice is shorter than the clip, a hard cut timer is used.
- Otherwise the natural `onPlayerComplete` event drives advancement.

`_advanceAndPlay()` advances the queue and — if **Random Pauses** is enabled —
waits a random pause before playing the next clip.

### 4.3 The `_playToken` guard
Asynchronous callbacks (duration listeners, fade timers, clip-end timers, pause
timers) capture the `_playToken` value at scheduling time. On fire they check
`_playToken == token`. Any state change that invalidates pending work (skip,
pause, reshuffle, remove, new clip) bumps the token, so stale callbacks become
no-ops. This is the key to avoiding race conditions across overlapping timers.

### 4.4 Fades
`_fadeIn()` / `_fadeOut()` ramp `AudioPlayer.setVolume` in ~20 steps over
`fadeInMs` / `fadeOutMs`. Effective volume is `layerVolume × masterVolume`,
clamped to `[0,1]`.

### 4.5 Skip (per-layer) 
`skip()` lets the user jump a single layer to a fresh clip:

```dart
Future<void> skip() async {
  if (!hasFiles || !_isPlaying) return;
  final oldPath = _currentPath;
  final token = ++_playToken;     // invalidate scheduled end/fade callbacks
  _cancelAll();
  _manuallyEnding = true;
  _fadeOut(() {                    // fade the current clip out…
    if (_playToken != token || !_isPlaying) return;
    _player.stop();
    _advanceQueue();
    if (_shuffledQueue.length > 1 && _shuffledQueue[_queueIndex] == oldPath) {
      _advanceQueue();            // …don't immediately repeat the same clip
    }
    _playCurrentClip();           // …then fade a new random clip in
  });
}
```

Properties:
- Uses the existing fade-out → switch → fade-in path, matching automatic clip
  transitions.
- **Bypasses the random pause** (unlike `_advanceAndPlay`) so the change is
  immediate.
- Avoids repeating the just-skipped clip when the layer has alternatives.
- Per-layer only; no global state is touched.

UI: `home_page.dart` adds a `skip_next_rounded` `IconButton` to each
`_LayerCard`, enabled only while that layer is playing, calling `layer.skip()`.

---

## 5. `PlayerController`

A thin coordinator (`player_controller.dart`):
- `addLayer` / `removeLayer` / `clearAll`, subscribing/unsubscribing listeners.
- `playAll` / `pauseAll` / `reshuffleAll` fan out to layers.
- `loadFromPack(PackImportResult)` clears the session, applies pack settings, and
  rebuilds layers from extracted files.
- Holds `coverImagePath` for the preview background.

---

## 6. Pack format (`.prcdrlaudio`)

A pack is a **ZIP archive** (via `archive`) with a JSON manifest. Despite the
custom extension it is a normal ZIP and can be inspected with any ZIP tool.

### 6.1 Layout inside the archive
```
manifest.json
cover.<ext>                        (optional)
layers/
├── 00_<LayerName>/
│   ├── 000_<clip>.wav
│   └── 001_<clip>.mp3
└── 01_<LayerName>/
    └── 000_<clip>.flac
```

### 6.2 `manifest.json`
```json
{
  "version": 1,
  "coverFile": "cover.png",
  "layers": [
    {
      "name": "Rain",
      "volume": 0.8,
      "files": ["layers/00_Rain/000_rain.wav", "layers/00_Rain/001_drip.wav"]
    }
  ],
  "settings": { "fadeInMs": 1000, "fadeOutMs": 1000, "randomizeTime": true, … }
}
```
- `settings` is produced by `AppSettings.toJson()` and re-applied via
  `applyJson()` (theme/master-volume are intentionally **not** persisted).
- File/folder names are sanitized for Windows (`_sanitize`) and prefixed with
  zero-padded indices to preserve order and avoid collisions.

### 6.3 Export / Import
- `exportPack()` builds archive paths and the manifest in one pass, adds the
  cover and every audio file as `ArchiveFile`s, ZIP-encodes, and writes the
  `.prcdrlaudio`.
- `importPack()` decodes the ZIP, requires `manifest.json` (else it throws "Not a
  valid .prcdrlaudio file"), extracts every entry under
  `…/Application Support/<app>/imports/<packName>/`, and resolves each manifest
  path to an absolute extracted path returned as `PackedLayer`s.

---

## 7. File association & launch-by-file (`file_association.dart`)

Two cooperating pieces make double-click / drag-onto-exe work.

### 7.1 Receiving the path
The Windows runner already forwards the command line to Dart:
`utils.cpp::GetCommandLineArguments()` collects argv (skipping argv[0]) and
`main.cpp` passes it via `project.set_dart_entrypoint_arguments(...)`. So Dart's
`main(List<String> args)` receives the clicked/dropped file path.

`packPathFromArgs(args)` returns the first argument that ends in
`.prcdrlaudio` **and** exists on disk. `HomePage` stores it as `initialPackPath`
and, in a post-frame callback, calls the shared `_loadPackFromPath()` (the same
loader used by the in-app importer, refactored out of `_importPack`).

> Both double-click (via the registered handler) and **drag-a-file-onto-the-exe**
> deliver the path the same way — as a launch argument — so one code path covers
> both.

### 7.2 Registering the type
`ensureFileAssociation()` runs on startup (Windows only, best-effort):

- Writes per-user keys under `HKCU\Software\Classes` — **no admin rights**:
  - `.prcdrlaudio` → ProgId `ProceduralAudioPlayer.Pack`
  - `ProceduralAudioPlayer.Pack` → friendly name + `DefaultIcon = "<exe>",0`
  - `…\shell\open\command` → `"<exe>" "%1"`
- Implemented by invoking `reg.exe add` via `Process.run`.
- **Idempotent / once-per-location:** a marker file in the app-support directory
  records the exe path it registered for. Subsequent launches with the same exe
  path skip all registry work (no `reg.exe` spawns). Moving the app and running
  it once refreshes the keys.

Failures are swallowed — the in-app **Import Pack** button always works
regardless of association state.

> **Note (single instance):** launching a second file while the app is open
> starts a second instance. A single-instance bring-to-front + load handoff is a
> possible future enhancement (e.g. a named mutex / local socket in the runner).

---

## 8. Settings model (`app_settings.dart`)

`AppSettings extends ChangeNotifier`. Mutations go through
`update(void Function(AppSettings))` which applies the change and notifies.
`toJson()` / `applyJson()` persist the procedural + visualizer parameters into
packs. Fields: fades, `randomizeTime`, clip-time fractions, random-pause bounds,
and visualizer (`colorCycleEnabled/Sec`, `pulseSpeedMs`). Theme and master volume
are session-only.

---

## 9. Visualizer (`home_page.dart`)

The PREVIEW tab's `_VisualizerPainter` (a `CustomPainter`) draws one ring per
layer; active layers pulse and emit an orbiting "comet" with a fading trail.
Three `AnimationController`s drive it: orbit, pulse (`pulseSpeedMs`), and an
optional hue cycle (`colorCycleSec`). Per-layer orbit angle/direction are kept in
maps and flipped when a layer changes clip, giving subtle variety. If a pack has
a cover image, `_CoverImageWidget` replaces the visualizer as the background.

An optional **external** projectM visualizer can be launched as a child process
(`_launchVisualizer`) if a `projectM_visualizer/` folder sits beside the exe; it
is killed on app exit via `AppLifecycleListener`.

---

## 10. Building & running

```bash
# from procedural_audio_player/
flutter pub get
flutter run -d windows          # debug
flutter build windows --release # release → build/windows/x64/runner/Release/
flutter analyze                 # static analysis (currently: no issues)
```

To test launch-by-file in development, pass a path as an argument:

```bash
flutter run -d windows -a "C:\path\to\pack.prcdrlaudio"
```

Distribute the entire `Release/` folder (the `.exe` plus its DLLs and `data/`).
On first run the app self-registers the `.prcdrlaudio` type for the current user.

---

## 11. Extension points / future work

- **Single-instance launch** so opening a second pack reuses the running window.
- **Drag a pack into the running window** (e.g. `desktop_drop`) in addition to
  drag-onto-exe.
- **Persist session/settings** to disk between runs (currently pack-only).
- **Per-layer skip animation** hook in the visualizer to react to manual skips.
- Bundling an installer (MSIX/Inno) to register the file type and icon at
  install time instead of first-run.
