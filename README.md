# MIDI Craft

A Norse-tinged builder and sky of songs where every block is a note, every structure is a song, and the world plays back at you. Everything turns: a song is a ring of blocks around you, time runs sunwise, height is pitch, materials are instruments, and crafted pattern ore nests as rings within rings and transposes by scale degree.

You stand on a dais at the center of your song. Any moment of it is one turn of the head away and every note is the same distance from you, so you compose by turning, never by walking or flying along a wall. The Tide sweeps round the ring and comes back to you every loop. (The spec's *Everything turns* section has the reasoning.)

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

## The Sky (where the game opens)

Music is a graph as much as a cycle. The Sky shows the song as a constellation you fly through: every note is a star, and lines of light are the relations between notes. A star flares when its note sounds and light runs along each line as the music moves from one end to the other. The idea comes from the constellation in me-timelines: a dark sky, several views of the same stars, and line layers you switch on and off. There's no ground, gravity or survival; you fly.

**Everything means something.** Up and paler is higher; bigger and brighter is louder; hue is a note's role in the key; a star keeps an afterglow after it sounds; lines between notes that rub shimmer; each instrument is heard from where its stars are sounding, louder and clearer up close; the sky warms at home and cools under tension. Each mapping follows research on how people match sound and sight (crossmodal correspondences, music-color emotion, roughness, auditory distance cues); the spec's *Meaning* section has the table and sources.

| | |
|---|---|
| Views | **1** Ensemble (each instrument has its own place around you and is heard from there; fly to one to hear it close) · **2** Phrase spiral (a turn per four bars, so repeats line up on spokes) · **3** Bar helix (a turn per bar, the same beat stacks in a column) · **4** Pitch spiral (circle of fifths around, octaves up) · **5** Night sky (the song once around the horizon, you at the center) · **6** Timeline. Stars glide between views in the order they play. |
| Lines | **Z** melody threads · **X** chords · **C** echoes (a note to its return in a later phrase) · **V** same note (the next time that pitch sounds in any voice) |
| Look | **L** what everything means · **B** colors: by feeling (gold home, coral settled, blue tension, violet outside the key), by instrument, or by time · **N** draw the song as it plays · **K** drums on/off · **H** hide the key list · aim at a star to read it (note, instrument, bar and beat, loudness, its role in the key) |
| Fly | Mouse to look, WASD, Space/Ctrl up and down, Shift fast. **F** follows the music. **P** play/stop, `,` `.` skip four bars. |
| Elsewhere | **M** goes to the Meadow's Ring (and back). Drop a `.mid` on the window to see and hear another song. |

## The Meadow

Press **F1** in game for the full list.

| | |
|---|---|
| Walk | WASD, Shift to run, Space to jump, double-tap Space to fly (Space up, Ctrl down). The bridge through the north gate leads out to the meadow. |
| Build | Click to place a note, hold and sweep sunwise (to the right) to stretch it. Right-click mines. Middle-click picks. Scroll or 1–0 chooses. `[` `]` change lane: lanes are rings further out (stepping past the last adds one). |
| The Tide | The world is already playing when you arrive. **P** stops; **P** again calls the Tide from the bar you're looking at (Shift-P jumps it there while it runs). `,` `.` change tempo. `-` `=` change loop length (the ring widens or narrows). |
| Pattern ore | Shift-drag selects, **C** crafts it into ore. **F** steps inside, Backspace steps out. **R** turns it west (retrograde), **T** flips it (inversion), **Y** forks an independent copy. |
| Ring view | **Tab**: a steady camera on the Ring's axis facing the active lane, so the lane reads as the prototype's 2D grid wrapped into a circle. It opens on whatever you were looking at. Click/drag to place, move and resize; double-click ore to enter; A/D turn (it never runs out: the loop wraps), W/S rise and sink, wheel zooms, Ctrl-wheel changes hotbar. |
| Keeping work | Ctrl-Z / Ctrl-Y undo and redo everything. Ctrl-S saves a snapshot. Ctrl-E exports. |
| World | N skips ahead in the day (Shift-N holds the time). F2 screenshot. F3 fps. K toggles snap-to-mode. G cycles velocity. |
| Import a MIDI file | Drop a `.mid` on the window, or run `godot --path . -- --import-midi=<file>`. Each channel becomes a lane (a ring), the song is cut into four-bar phrases, each phrase becomes pattern ore (exact repeats share one ore), and the ore goes round the home Ring in order, so the whole song is one turn of the Tide. Your previous world is snapshotted first. |
| MIDI keyboard | Plays along live; while the Tide runs, notes drop in at the Tide in the active lane. |

Exports land in `Documents/MIDI Craft/<song> <time>/`: the song as a Type 1 MIDI file (one track per lane and instrument, tempo and 4/4 in track 0, GM program hints, drums on channel 10, padded to the full loop), one MIDI file per pattern ore, a WAV stem per track (rendered offline, loop-seamless), and the world file.

Your world autosaves every 30 seconds and on quit to `user://world.json`, with versioned snapshots in `user://snapshots/` (every 5 minutes of changes, and on Ctrl-S). Worlds saved by the web prototype load too.

## How it's built

```
extension/            C++ GDExtension: the audio engine (timing lives on the audio thread)
  src/engine.*        sequencer + synth voices, pure C++, lock-free rings, no allocation on the audio thread
  src/song_stream.*   SongStream (AudioStream, one per Ring) and SongRenderer (offline renders, tests)
game/song/            the song graph: patterns, commands and undo, compiler, MIDI read/write, export, autosave
game/world/           the Meadow, the Ring (time as a circle), day and night, low-poly mesh builders, pixel textures
game/sky/             the Sky: the song as a constellation (stars, relation lines, views)
game/build/           what your hands do: Builder (all edits as commands), first-person building, Ring view
game/ui/hud.gd        heads-up display and Ring view labels
game/shaders/         blocks, echoes, the Tide, ripples, grass, foliage, terrain, water, banners
tests/                headless unit tests, an end-to-end smoke test, an audio benchmark
```

**Timing.** GDScript edits the song and draws the reaction; the C++ engine plays it. Every event time is computed from an anchor sample by multiplication, never accumulated, so a 10-minute loop doesn't drift however the host slices audio blocks. Edits compile to an event list that's swapped into the audio thread atomically. Note-ons come back through a lock-free ring and the Ring fires each flash when the latency-compensated playhead reaches it.

**Every edit is a command.** Placing, mining, crafting, transforming, length and tempo changes are serializable commands applied to the song graph, each returning its inverse. That gives one global undo history, autosave and snapshots, and it's what multiplayer sync can build on later.

**Voices.** Oak is a modal marimba, stone a filtered-noise thud, hide a pitched membrane, bronze an FM bell, crystal an additive glass lead with slow beating, wool a detuned-saw pad. Drum patterns use a General MIDI kit.

**What you see is what you hear.** Blocks swell and glow on each hit, tinted by scale degree (root gold, stable warm, tension cool). Pattern ore shows its inner melody as veins on its face and as *echoes*: faint blocks at the pitches the ore actually sounds, which light up exactly when they play. The hearthstone pulses on the root. Ripples of displaced air rise from every note. The Tide is a band of light that sweeps sunwise round the Ring; a hand of light on the dais points at it, and the music's sound rides it gently round you, so you can hear where it is before you turn. Blocks are curved segments, one per step, so long notes follow the circle.

**The Meadow.** Ionian, golden hour first. The home Ring is a henge in a round well: the dais you stand on is level with the meadow, bass lives down in the earth and leads up in the sky, and the well's strata mark octaves. A standing stone marks every bar, lintels crown it, the loop begins at the north gate, and the dais rim is a clock face of beat studs and bar numbers. Longer loops make wider rings so a step stays about 0.6 m. Time of day runs on the world clock: one day is 512 bars (about 18 minutes at 100 bpm), golden hours linger at half speed and nights pass at double speed. You arrive as the light turns gold, about two minutes before the first sunset. Wind is a shared shader global, so grass, trees and banners lean together. Footsteps land on the beat and pick notes from the mode. Resting by the hearth makes you Attuned.

## Tests

```sh
godot --headless --path . --import                         # once, to build the class cache
godot --headless --path . --script res://tests/run_tests.gd   # 1,200+ checks
godot --headless --path . -- --capture --smoke             # end-to-end, drives the real scene
godot --headless --path . --script res://tests/bench_audio.gd
```

The unit tests cover scale-degree math, the compiler and every transform, commands and undo, world-file round trips (including prototype worlds), a **lossless MIDI round trip** of every pattern, and the engine: **exact sample timing over 10 minutes with jittery block sizes**, no drift at a non-integer tempo, tempo changes, live edits mid-loop, clean output from every voice, and loop-exact stems.

**Playtest bot.** `tests/playtest.gd` plays a whole session through the real controls (synthetic mouse-look, clicks and keys; it never grabs your cursor): arrives to the playing world on the dais, turns to every bar of the loop without taking a step, builds and stretches a melody by aiming the crosshair, calls the Tide onto it, edits live, mines and undoes, crafts ore in Ring view, places a transposed copy, turns it, steps inside, undoes, flies along with the Tide. Something is always playing and moving, so the recording is worth watching. It checks that every block lands in the cell you aimed at and measures frame times and hitches, rebuild cost per edit, light-to-sound timing, and how long until you hear an edit.

```sh
godot --path . --windowed --resolution 1920x1080 -- --capture --playtest
# record it, with sound (Movie Maker), then make an mp4:
godot --path . --windowed --resolution 1920x1080 --write-movie playtest.avi --fixed-fps 30 -- --capture --playtest
ffmpeg -i playtest.avi -c:v libx264 -crf 20 -pix_fmt yuv420p -c:a aac playtest.mp4
```

The report lands in `user://playtest/report.json`. Latest real-time run on an RTX 3070 (the Ring): 32/32 checks; every note between 12.4 and 16.8 m from where you stand; all 8 bars reached by turning alone in 2.4 s; about 10 ms to recompile and redraw per edit; light within 3 ms of sound (median); a live edit heard exactly when the Tide reaches it; Shift-P plays what you're looking at in about a second; no stalls over 33 ms after startup apart from Ring view's first open.

A guided flight through the Sky, recorded with sound (it plays whatever song your world holds):

```sh
godot --path . --windowed --resolution 1920x1080 --write-movie sky.avi --fixed-fps 30 -- --sky-tour
```

Scripted captures for the screenshot test and benchmarks (never touch your saved world):

```sh
godot --path . --windowed --resolution 1920x1080 --write-movie shots/f.png --fixed-fps 30 --quit-after 45 -- --capture --pose=1
#   --pose=0..4   --night  --noon  --ring-view  --inside
godot --path . -- --capture --bench --stress   # 20,000 blocks, prints fps
```

Measured on an RTX 3070 at 1080p: about 140 fps with the demo song, and about 137 fps with 20,000 placed blocks playing at full polyphony (spec target: 60). The engine renders 96 voices in roughly 10–16% of one core.

## Status against the spec

| Milestone | State |
|---|---|
| **M0 Sound spike** | Done. GDExtension sequencer on the audio thread with six material voices and a drum kit; prototype flatten and MIDI writer ported; timing and MIDI round-trip tests pass. *Still to do by hand:* open an export in Ableton and confirm by ear. |
| **M1 Meadow vertical slice** | Playable: one lit, fogged biome, 6 materials, the Tide, pattern ore with crafting, stepping inside, scale-degree transposition, Ring view, undo, autosave, export. *Still needed:* the playtest gates (5 playtesters each make a loop; someone stops to watch the Tide) and the screenshot test on real playtest footage. |
| M2 Henges and listening | Not started. |
| M3 The biome road | Not started. Mode, palette and biome tables are in place (`game/song/scale.gd`). |
| M4 Inspiration engines | Partly: the ore transforms are in the compiler and tested (retrograde, inversion, time scale, mode dye); turn and flip are in the game. Plinths and dyes have no in-world objects yet. No engines yet. |
| M5 Survival and noise | Dropped: survival doesn't fit the vision. |
| M6 Single-player 1.0 | Partly: versioned snapshots, MIDI keyboard input, and MIDI import (drop a file on the window). Live MIDI out not started. |

Known rough edges: ore isn't yet drawn as small turning wheels; the Tide and ore still want an art pass; every edit recompiles the whole open pattern (fine at demo scale, slow with many thousands of blocks); per-Ring tempo phase-locked to the world clock isn't implemented (all Rings share the song tempo).
