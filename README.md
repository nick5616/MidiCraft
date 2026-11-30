# MIDI Craft

A Norse-tinged survival builder where every block is a note, every structure is a song, and the world plays back at you. Height is pitch, east is time, materials are instruments, and crafted pattern ore nests and transposes by scale degree.

This repo is the Godot build of the spec *MIDI Craft: Godot game spec* (Nov 30, 2026). It currently covers **M0 (sound spike)** and the **M1 vertical slice (the Meadow)**, plus a few pieces from later milestones. See [Status against the spec](#status-against-the-spec).

## Running it

Requirements: Godot 4.7 (4.5+ works), and to build the audio engine, Python with SCons and a C++17 compiler (MSVC 2019+ on Windows).

```sh
# 1. Get the C++ bindings (a git submodule)
git submodule update --init

# 2. Build the audio engine GDExtension into bin/
cd extension
python -m pip install scons
python -m SCons platform=windows target=template_debug     # for the editor and dev runs
python -m SCons platform=windows target=template_release   # for exported builds
cd ..

# 3. Run
godot --path .
```

Without the compiled engine the game still opens, but it's silent and the HUD says so.

## Playing

Press **F1** in game for the full list.

| | |
|---|---|
| Walk | WASD, Shift to run, Space to jump, double-tap Space to fly (Space up, Ctrl down) |
| Build | Click to place a note, hold and sweep east to stretch it. Right-click mines. Middle-click picks. Scroll or 1–0 chooses. `[` `]` change lane (stepping past the last lane adds one). |
| The Tide | The world is already playing when you arrive. **P** stops; **P** again calls the Tide from the bar you're looking at (Shift-P jumps it there while it runs). `,` `.` change tempo. `-` `=` change phrase length. |
| Pattern ore | Shift-drag selects, **C** crafts it into ore. **F** steps inside, Backspace steps out. **R** turns it west (retrograde), **T** flips it (inversion), **Y** forks an independent copy. |
| Loom view | **Tab**: a snapped orthographic camera on the active lane, the prototype's 2D grid. It opens on whatever you were looking at. Click/drag to place, move and resize; double-click ore to enter; WASD pans, wheel zooms, Ctrl-wheel changes hotbar. |
| Keeping work | Ctrl-Z / Ctrl-Y undo and redo everything. Ctrl-S saves a snapshot. Ctrl-E exports. |
| World | N skips ahead in the day (Shift-N holds the time). F2 screenshot. F3 fps. K toggles snap-to-mode. G cycles velocity. |
| MIDI keyboard | Plays along live; while the Tide runs, notes drop in at the Tide in the active lane. |

Exports land in `Documents/MIDI Craft/<song> <time>/`: the song as a Type 1 MIDI file (one track per lane and instrument, tempo and 4/4 in track 0, GM program hints, drums on channel 10, padded to the full loop), one MIDI file per pattern ore, a WAV stem per track (rendered offline, loop-seamless), and the world file.

Your world autosaves every 30 seconds and on quit to `user://world.json`, with versioned snapshots in `user://snapshots/` (every 5 minutes of changes, and on Ctrl-S). Worlds saved by the web prototype load too.

## How it's built

```
extension/            C++ GDExtension: the audio engine (timing lives on the audio thread)
  src/engine.*        sequencer + synth voices, pure C++, lock-free rings, no allocation on the audio thread
  src/song_stream.*   SongStream (AudioStream, one per Loom) and SongRenderer (offline renders, tests)
game/song/            the song graph: patterns, commands and undo, compiler, MIDI read/write, export, autosave
game/world/           the Meadow, the Loom, day and night, low-poly mesh builders, pixel textures
game/build/           what your hands do: Builder (all edits as commands), first-person building, Loom view
game/ui/hud.gd        heads-up display and Loom view labels
game/shaders/         blocks, echoes, the Tide, rings, grass, foliage, terrain, water, banners
tests/                headless unit tests, an end-to-end smoke test, an audio benchmark
```

**Timing.** GDScript edits the song and draws the reaction; the C++ engine plays it. Every event time is computed from an anchor sample by multiplication, never accumulated, so a 10-minute loop doesn't drift however the host slices audio blocks. Edits compile to an event list that's swapped into the audio thread atomically. Note-ons come back through a lock-free ring and the Loom fires each flash when the latency-compensated playhead reaches it.

**Every edit is a command.** Placing, mining, crafting, transforming, length and tempo changes are serializable commands applied to the song graph, each returning its inverse. That gives one global undo history, autosave and snapshots, and it's what multiplayer sync can build on later.

**Voices.** Oak is a modal marimba, stone a filtered-noise thud, hide a pitched membrane, bronze an FM bell, crystal an additive glass lead with slow beating, wool a detuned-saw pad. Drum patterns use a General MIDI kit.

**What you see is what you hear.** Blocks swell and glow on each hit, tinted by scale degree (root gold, stable warm, tension cool). Pattern ore shows its inner melody as veins on its face and as *echoes*: faint blocks at the pitches the ore actually sounds, which light up exactly when they play. The hearthstone pulses on the root. Rings of displaced air rise from every note. The Tide is a wall of light that sweeps east through the Loom.

**The Meadow.** Ionian, golden hour first. The home Loom stands in a ravine so bass lives in the earth and leads in the sky; ravine strata mark octaves. Time of day runs on the world clock: one day is 512 bars (about 18 minutes at 100 bpm), golden hours linger at half speed and nights pass at double speed. You arrive as the light turns gold, about two minutes before the first sunset. Wind is a shared shader global, so grass, trees and banners lean together. Footsteps land on the beat and pick notes from the mode. Resting by the hearth makes you Attuned.

## Tests

```sh
godot --headless --path . --import                         # once, to build the class cache
godot --headless --path . --script res://tests/run_tests.gd   # 1,200+ checks
godot --headless --path . -- --capture --smoke             # end-to-end, drives the real scene
godot --headless --path . --script res://tests/bench_audio.gd
```

The unit tests cover scale-degree math, the compiler and every transform, commands and undo, world-file round trips (including prototype worlds), a **lossless MIDI round trip** of every pattern, and the engine: **exact sample timing over 10 minutes with jittery block sizes**, no drift at a non-integer tempo, tempo changes, live edits mid-loop, clean output from every voice, and loop-exact stems.

**Playtest bot.** `tests/playtest.gd` plays a whole session through the real controls (synthetic mouse-look, clicks and keys; it never grabs your cursor): arrives to the playing world, walks to the Loom, builds and stretches a melody by aiming the crosshair, calls the Tide onto it, edits live, mines and undoes, crafts ore in Loom view, places a transposed copy, turns it, steps inside, undoes, flies along with the Tide. Something is always playing and moving, so the recording is worth watching. It checks that every block lands in the cell you aimed at and measures frame times and hitches, rebuild cost per edit, light-to-sound timing, and how long until you hear an edit.

```sh
godot --path . --windowed --resolution 1920x1080 -- --capture --playtest
# record it, with sound (Movie Maker), then make an mp4:
godot --path . --windowed --resolution 1920x1080 --write-movie playtest.avi --fixed-fps 30 -- --capture --playtest
ffmpeg -i playtest.avi -c:v libx264 -crf 20 -pix_fmt yuv420p -c:a aac playtest.mp4
```

The report lands in `user://playtest/report.json`. Latest real-time run on an RTX 3070: 31/31 checks, median frame 6.9 ms, about 6 ms to recompile and redraw per edit, light within 2 ms of sound (median), a live edit heard exactly when the Tide reaches it, and Shift-P plays what you're looking at in about a second. The only stalls over 33 ms are at startup and one of about 160 ms when stepping into or out of ore (likely the GI rebuilding after the jump; hidden by the fade).

Scripted captures for the screenshot test and benchmarks (never touch your saved world):

```sh
godot --path . --windowed --resolution 1920x1080 --write-movie shots/f.png --fixed-fps 30 --quit-after 45 -- --capture --pose=1
#   --pose=0..4   --night  --noon  --loom-view  --inside
godot --path . -- --capture --bench --stress   # 20,000 blocks, prints fps
```

Measured on an RTX 3070 at 1080p: about 140 fps with the demo song, and about 137 fps with 20,000 placed blocks playing at full polyphony (spec target: 60). The engine renders 96 voices in roughly 10–16% of one core.

## Status against the spec

| Milestone | State |
|---|---|
| **M0 Sound spike** | Done. GDExtension sequencer on the audio thread with six material voices and a drum kit; prototype flatten and MIDI writer ported; timing and MIDI round-trip tests pass. *Still to do by hand:* open an export in Ableton and confirm by ear. |
| **M1 Meadow vertical slice** | Playable: one lit, fogged biome, 6 materials, the Tide, pattern ore with crafting, stepping inside, scale-degree transposition, Loom view, undo, autosave, export. *Still needed:* the playtest gates (5 playtesters each make a loop; someone stops to watch the Tide) and the screenshot test on real playtest footage. |
| M2 Henges and listening | Not started. |
| M3 The biome road | Not started. Mode, palette and biome tables are in place (`game/song/scale.gd`). |
| M4 Inspiration engines | Partly: the ore transforms are in the compiler and tested (retrograde, inversion, time scale, mode dye); turn and flip are in the game. Plinths and dyes have no in-world objects yet. No engines yet. |
| M5 Survival and noise | Not started. |
| M6 Single-player 1.0 | Partly: versioned snapshots and MIDI keyboard input. MIDI import is not wired to the UI yet (the reader exists and is tested); live MIDI out not started. |

Known rough edges: the pocket-world island is plain; the Tide and ore still want an art pass; every edit recompiles the whole open pattern (fine at demo scale, slow with many thousands of blocks); per-Loom tempo phase-locked to the world clock isn't implemented (all Looms share the song tempo).
