# MIDI Craft

## Run it

Requirements: Godot 4.7 (4.5+ works), Python with SCons, and a C++17 compiler (MSVC 2019+ on Windows).

```sh
git submodule update --init

cd extension
python -m pip install scons
python -m SCons platform=windows target=template_debug     # editor and dev runs
python -m SCons platform=windows target=template_release   # exported builds
cd ..

godot --path .
```

Without the compiled audio engine the game still opens, but silent. It opens in the Sky, with its controls listed on screen (**H** hides them). **M** goes to the Meadow, where **F1** shows the controls. Drop a `.mid` on the window to load a song.

## Add to it

```
extension/src/   C++ audio engine (GDExtension): sequencer, synth voices, SongStream
game/song/       song graph, commands + undo, compiler, MIDI read/write, export
game/world/      the Meadow and the Ring
game/sky/        the Sky (song as a constellation)
game/build/      building and Ring view
game/ui/         HUD
tests/           unit tests, smoke test, playtest bot, audio benchmark
```

Every edit to the song is a command that returns its inverse, so add new edits as commands. After changing C++ in `extension/src/`, rebuild with SCons (above).

Before committing, run the tests:

```sh
godot --headless --path . --import                            # once, builds the class cache
godot --headless --path . --script res://tests/run_tests.gd   # unit tests
godot --headless --path . -- --capture --smoke                # end-to-end smoke test
```

Playtest bot (plays a full session through the real controls; report in `user://playtest/report.json`):

```sh
godot --path . --windowed --resolution 1920x1080 -- --capture --playtest
```
