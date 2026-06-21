# Procedural Audio Player — User Manual

Procedural Audio Player is a desktop app for **generative ambient soundscapes**.
Instead of playing one track on a loop, you stack several independent *layers*
(for example: rain, wind, distant thunder, a drone pad). Each layer shuffles
through its own pool of clips, fades them in and out, plays random slices, and
inserts random pauses — so the mix never repeats the same way twice.

> 📷 _Screenshot:_ `screenshots/main-layers.png`
>
> ![Main window](screenshots/main-layers.png)

---

## 1. Quick start

1. Launch the app.
2. Click **Import Folder**, **Import Pack**, or **Add Layer** to get sound in.
3. Press the big **▶ Play** button at the bottom.
4. Switch to the **PREVIEW** tab to watch the visualizer and the listening timer.

That's it — the player will keep generating an evolving mix until you pause it.

---

## 2. Concepts

| Term | Meaning |
|---|---|
| **Layer** | An independent voice in the mix. Holds a pool of audio files and plays one at a time, shuffled. |
| **Clip / sample** | A single audio file inside a layer. |
| **Pack** (`.prcdrlaudio`) | A single shareable file bundling all layers, their audio, your settings, and an optional cover image. |
| **Randomize (🎲)** | Global toggle. When on, each clip starts at a random point and plays for a random length. |
| **Reshuffle** | Re-randomizes the play order of every layer and restarts the mix. |

---

## 3. The main screen

The window has two tabs and a persistent control bar.

### LAYERS tab
Lists every layer as a card. From top to bottom a card shows:

- **Play / Pause** for that layer alone.
- **⏭ Skip** — fades out the current clip and switches to a new random clip *in
  that layer only* (see §4).
- The layer **name** and the clip currently playing.
- A **file-count badge** and a **×** to remove the whole layer.
- A **volume slider** for that layer.
- The **file list** (the active clip is highlighted; each file has its own × to remove it).
- **+ Add files** to add more audio to the layer.

> 📷 _Screenshot:_ `screenshots/layer-card.png`
>
> ![Layer card](screenshots/layer-card.png)

### PREVIEW tab
A full-screen ambient visualizer. Each layer is a ring; active layers pulse and
emit an orbiting comet. A **listening timer** counts how long the current mix
has been playing. If the loaded pack has a cover image, it is shown as the
background instead of the visualizer.

> 📷 _Screenshot:_ `screenshots/preview-visualizer.png`
>
> ![Visualizer](screenshots/preview-visualizer.png)

### Master volume
The slider just above the bottom bar scales **all** layers at once.

### Bottom control bar
From left to right:

| Button | Action |
|---|---|
| ⚙ Settings | Open the Settings page (§6). |
| 📂 Import folder | Turn each subfolder of a folder into a layer. |
| 📦 Import pack | Open a `.prcdrlaudio` file. |
| ▶ / ⏸ Play / Pause | Start or stop the whole mix. |
| 🎲 Randomize | Toggle random clip start/length globally. |
| 🔀 Reshuffle | Re-randomize and restart all layers. |
| 📊 Visualizer | Launch the external projectM visualizer (if bundled). |

---

## 4. Skip a layer (per-layer)

Each layer card has a **⏭ Skip** button next to its play/pause control.

Pressing it will:

1. **Fade out** the clip currently playing on that layer (using your *Fade out*
   setting).
2. Pick a **new random clip** from that same layer (it avoids immediately
   repeating the clip you just skipped when alternatives exist).
3. **Fade the new clip in** and continue — bypassing any pending random pause so
   the change feels immediate.

The button is only active while that layer is playing. Skipping one layer does
not affect any other layer.

---

## 5. Getting audio in

There are three ways to populate the player. Supported audio formats:
`mp3, wav, flac, m4a, aac, ogg, opus`.

### Import Folder
Pick a folder. **Each immediate subfolder becomes a layer**, and the audio files
inside it become that layer's clips. Subfolders with no audio are skipped.

```
MySoundscape/
├── Rain/        → layer "Rain"
│   ├── rain1.wav
│   └── rain2.wav
├── Wind/        → layer "Wind"
│   └── gust.flac
└── Thunder/     → layer "Thunder"
    └── boom.mp3
```

### Add Layer + Add files
Create an empty layer manually, then use **+ Add files** on the card to pick
individual audio files.

### Import Pack
Open a `.prcdrlaudio` file. This **replaces** the current session with the
pack's layers, audio, settings, and cover image. (See §7 for opening packs by
double-click.)

> 📷 _Screenshot:_ `screenshots/empty-state.png`
>
> ![Empty state](screenshots/empty-state.png)

---

## 6. Settings

Open with the ⚙ button. All changes apply live.

- **Theme** — 12 accent colors for the UI and visualizer.
- **Fades**
  - *Fade in* / *Fade out* (0–3 s): how clips ease in and out — also used by the
    Skip button.
- **Random Clip Times** (active only when 🎲 is on)
  - *Max start point* — how far into a clip playback may begin.
  - *Min / Max play length* — how much of the remaining clip to play.
- **Random Pauses**
  - Toggle silence between clips, with *Min* / *Max* pause length.
- **Visualizer**
  - *Color cycling* and its speed; *Pulse speed*.

> 📷 _Screenshot:_ `screenshots/settings.png`
>
> ![Settings](screenshots/settings.png)

---

## 7. Packs (`.prcdrlaudio` files)

A pack is a self-contained, shareable file (a ZIP under the hood) holding every
layer's audio, your settings, and an optional cover image.

### Export
On the LAYERS tab footer, click **Export Pack**. Give it a name, optionally pick
a **cover image**, and choose where to save. The result is a single
`yourname.prcdrlaudio` file you can share or back up.

> 📷 _Screenshot:_ `screenshots/export-dialog.png`
>
> ![Export dialog](screenshots/export-dialog.png)

### Open a pack by double-click or drag
The app registers the `.prcdrlaudio` file type with Windows the first time you
run it (per-user; no administrator rights needed). After that you can:

- **Double-click** any `.prcdrlaudio` file in Explorer, **or**
- **Drag** a `.prcdrlaudio` file onto the app's `.exe`,

and the player opens and loads it automatically.

**Notes**
- The association points at the exact location of the `.exe`. If you move the
  app, just run it once from the new location to refresh the association.
- If double-click doesn't open the app yet (e.g. another program claimed the
  type), right-click the file → **Open with** → **Choose another app** →
  select the player and tick *Always*.

---

## 8. Troubleshooting

| Problem | Fix |
|---|---|
| "No subfolders with audio files found" | Import Folder needs **subfolders** containing audio, not loose files. Use Add Layer for loose files. |
| A layer shows "no files" | Add clips with **+ Add files**, or remove the empty layer. |
| Double-click doesn't open packs | Run the app once normally to register the type, or set it via Explorer's **Open with → Always**. |
| Import failed | The file may be corrupt or not a real pack. Re-export it. |
| Visualizer button does nothing | The external `projectM_visualizer` folder must sit next to the app `.exe`. The built-in PREVIEW tab always works. |

---

_See `TECHNICAL.md` for architecture and developer notes._
