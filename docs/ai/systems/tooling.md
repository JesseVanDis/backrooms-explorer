# System: Tooling

> **Status:** implemented
> **Code:** `tools/parse.sh`, `tools/static_check.sh`, `tools/auto_subtitle.sh`, `tools/auto_subtitle/`, `tools/text-to-speech.sh`, `tools/text-to-speech/`, `tools/docker_gpu.sh`, `assets/scripts/utils/static_analysis.gd`

## 1. Static checking

`tools/static_check.sh` is the project's only correctness gate. It `cd`s to the repository root
itself, so it can be run from anywhere.

Whole project (every `.gd` file found by `find . -name "*.gd"`):

```bash
tools/static_check.sh
```

Single file (the argument must end in `.gd` and exist, otherwise it prints
`Error: Argument '<x>' is not a valid .gd file.` and exits `1`):

```bash
tools/static_check.sh assets/scripts/player.gd
```

For each file it prints `checking file: '<path>'` and runs:

```bash
godot --headless --path . --check-only --script "<file>"
```

**What it temporarily does to `project.godot`.** Before checking anything, the script rewrites the
`[debug]` section so that every enabled warning becomes an **error**:

1. Copies `project.godot` to a temp file and installs a `trap cleanup EXIT` that moves the copy back
   - so `project.godot` is restored even if the run is interrupted. (If the process is killed hard,
   the trap does not run and `project.godot` may be left in the escalated state; `git diff` will
   show it.)
2. Collects warning settings from two sources: the current `[debug]` section of `project.godot`
   (via `sed`) and the output of
   `godot --headless --path . --script res://assets/scripts/utils/static_analysis.gd`.
   That script is a headless `SceneTree` that walks `ProjectSettings.get_property_list()`, keeps
   every property starting with `debug/gdscript/warnings/`, prints `"<name without debug/>=<value>"`
   and then `quit()`s - i.e. it reports the engine defaults as well as the overrides.
3. Keeps only the lines ending in `=1` or `=2`, de-duplicates them with `sort -u`, and rewrites
   every `=1` to `=2` (`1` = warn, `2` = error in Godot's warning levels). Settings at `0`
   (disabled) are dropped.
4. Splices that block back into the `[debug]` section with `awk` and writes the result over
   `project.godot` for the duration of the run.

Effect: **any warning that is enabled at all becomes a hard error during the check**, so a clean run
means warning-free as well as error-free.

> **Hard rule (AGENTS.md):** `tools/static_check.sh` must pass before a change is considered done.
> Run it on the files you touched at minimum.
>
> Note the single-file branch `exit 0`s right after the `godot` call, so the shell exit status of
> the script does not reflect the check result - read the printed output.

## 2. Enabled GDScript warnings

From the `[debug]` section of `project.godot`. Values: `0` = ignore, `1` = warn, `2` = error.
`static_check.sh` promotes every `1` to `2` while it runs.

| Setting | Value | What it means in practice |
|---|---|---|
| `gdscript/warnings/untyped_declaration` | `1` | Every `var`, parameter and return must carry a type. **This is why the project rule "use type hinting even for basic variables like booleans and floats" is not optional** - `var is_done = false` fails the check, `var is_done: bool = false` passes. Inferred `:=` counts as typed |
| `gdscript/warnings/unsafe_property_access` | `1` | Reading/writing a property on a `Variant` or loosely typed value. Forces typed locals before touching members, e.g. `var body: RigidBody3D = ...` instead of poking at an untyped `Node` |
| `gdscript/warnings/unsafe_method_access` | `1` | Calling a method on a value whose type the compiler cannot verify. This is why dynamic probing is done with `has_method(...)` plus `call(...)` (see `level_transition.gd`) rather than a direct call |
| `gdscript/warnings/unsafe_cast` | `1` | A cast the compiler cannot prove safe; prefer `is` checks before `as` |
| `gdscript/warnings/unsafe_call_argument` | `1` | Passing an argument whose type cannot be verified against the parameter type |
| `gdscript/warnings/missing_await` | `1` | Calling a coroutine without `await`. This is why `await _level_transition.update()` is written with `await` even though the call looks synchronous |
| `gdscript/warnings/int_as_enum_without_cast` | `0` | **Disabled** - raw ints may be assigned to enum-typed values |
| `gdscript/warnings/int_as_enum_without_match` | `0` | **Disabled** - an int need not match a known enum value |
| `gdscript/warnings/inference_on_variant` | `1` | `:=` inferring from something `Variant`-typed, which silently produces a `Variant` |
| `gdscript/warnings/native_method_override` | `1` | Shadowing an engine method by accident |
| `gdscript/warnings/get_node_default_without_onready` | `1` | `$Node` in a member initialiser without `@onready`, which would run before the node exists |
| `gdscript/warnings/onready_with_export` | `1` | `@onready` combined with `@export` - the export value would be overwritten |
| `gdscript/warnings/property_used_as_function` | `2` | Already an error: calling a property as if it were a method |
| `gdscript/warnings/constant_used_as_function` | `2` | Already an error: calling a constant |
| `gdscript/warnings/function_used_as_property` | `2` | Already an error: referencing a function without calling it where a value is expected |

- unclear: these are only the keys present in `project.godot`. `static_analysis.gd` additionally
  reports every other `debug/gdscript/warnings/*` setting at its engine default, and those defaults
  are promoted to errors too if they are `1`. Run `tools/static_check.sh` and inspect the
  `[debug]` section mid-run (or the script output) to see the full effective list.

## 3. Asset parsing

`tools/parse.sh` prepares source assets for Godot import. (`tools/` carries a `.gdignore`, so the
engine ignores the folder.)

Run all default tasks (currently: check ffmpeg, then convert every `voice` folder):

```bash
tools/parse.sh
```

Help:

```bash
tools/parse.sh --help
```

FLAC to OGG conversion:

```bash
tools/parse.sh --flac_to_ogg_for_import                 # scan mode
tools/parse.sh --flac_to_ogg_for_import [IN] [OUT]      # explicit folders
```

- With **no** `IN`/`OUT`, it runs `find . -type d -name "voice"` and processes every `voice` folder
  it finds. For each one it creates `<voice>/gen/`, drops a `README.txt` in it if absent
  ("This folder contains files converted via tools/parse.sh. Do not edit the .ogg files. instead
  please change the .flac files, and run the parse.sh"), and converts every `*.flac` at depth 1 into
  `<voice>/gen/<name>.ogg`.
- With `IN` and `OUT` given, it converts `IN/*.flac` (depth 1) into `OUT/*.ogg`, creating `OUT` and
  a shorter `README.txt` if needed. A non-existent `IN` prints an error and exits `1`.
- Any other first argument prints the help and exits `1`.

**mtime cache.** `TRACKING_FILE="$(dirname "$0")/.parse_sh_latest_changes.txt"`, i.e.
`tools/.parse_sh_latest_changes.txt`. It stores one `"<path>:<epoch mtime>"` line per converted
`.flac` (`stat -c %Y`). A file is reconverted only when the cache is missing, has no entry for it,
or the current mtime is greater than the recorded one; otherwise the script prints
`Skipping <file> (unchanged)`. Delete the cache file to force a full reconvert.

**ffmpeg dependency.** `check_ffmpeg` runs before any conversion and exits `1` with
`Error: ffmpeg is not found on the machine. Please install it to continue.` if `ffmpeg` is not on
`PATH`. The actual command is:

```bash
ffmpeg -i "$flac_file" -y -acodec libvorbis "$output_file"
```

so the local ffmpeg build must have `libvorbis`. Output is suppressed; a failure prints
`Error: Failed to convert <file>` and the cache entry is **not** updated, so the next run retries.

> **Project rule (AGENTS.md):** when changing the parsing tools, **only** invoke `tools/parse.sh` to
> verify the changes. Do not write a separate verification script for it.

Related: the `.srt` subtitle files stay in the `voice/` folder and are *not* touched by `parse.sh` -
see [./ui_subtitles.md](./ui_subtitles.md). They can be generated with `tools/auto_subtitle.sh`, see below.

### Automatic subtitles

`tools/auto_subtitle.sh` creates a `<name>_sub_en.srt` next to every `voice_*.flac` that has none yet.
Existing subtitles are never overwritten; delete an `.srt` to have it generated again.

```bash
tools/auto_subtitle.sh             # whole project
tools/auto_subtitle.sh [FOLDER]    # only this folder
```

1. Builds the docker image `backrooms-auto-subtitle` from `tools/auto_subtitle/Dockerfile`, with
   [Whisper](https://github.com/openai/whisper). The container only gets the folders that need a subtitle.
2. Transcribes the files with Whisper. It uses the NVIDIA GPU when that is usable, and otherwise the CPU,
   which is much slower. When the GPU fails halfway, for example because its memory is full, it continues on
   the CPU. `WHISPER_MODEL` overrides the model (default `turbo`).
3. Takes the text from `<name>.flac.gen.conf` when `tools/text-to-speech.sh` made the sound, and only the
   timing from Whisper. For other recordings the text is what Whisper heard.
4. Starts a new cue after each sentence, at a silence, and when a cue gets too long, and writes the `.srt`.

Everything runs on this machine, and only `docker` has to be installed. The base image and all python packages
(`tools/auto_subtitle/requirements.txt`) are pinned, and Whisper checks the checksum of its model. The Debian
packages (`ffmpeg`, `gcc`, `libc6-dev`) are not pinned. Remove everything with `docker rmi backrooms-auto-subtitle` and
`docker volume rm backrooms-auto-subtitle-models`.

Always check the result by ear: the timing can be wrong, and Whisper can mishear screams, stretched words and
very short clips.

### Text to speech

`tools/text-to-speech.sh` speaks the lines of every `lines.md` with
[Qwen3-TTS](https://github.com/QwenLM/Qwen3-TTS), in a cloned voice per actor. It runs locally.

```bash
tools/text-to-speech.sh             # every lines.md in the project
tools/text-to-speech.sh [FOLDER]    # only the ones in this folder
```

- **Sections.** The tables below these headers are read, and columns are found by their name. All other
  text is ignored.

  | Header        | Columns                                      | `base.md` | `lines.md`                       |
  |---------------|----------------------------------------------|-----------|----------------------------------|
  | `## Settings` | `Setting`, `Value`                           | defaults  | optional, overrides per setting  |
  | `## Emotions` | `Emotion`, `Description`                     | defaults  | optional, adds or overrides      |
  | `## Actors`   | `Actor`, `ReferenceAudio`, `Reference_Text`, optional `Speed` | defaults  | optional, overrides per actor    |
  | `## Lines`    | `Actor`, `Text`, optional `Filename`, `Seed` | ignored   | the lines to speak               |

- **Settings.** `tools/text-to-speech/base.md` holds the defaults: `language`, `default_temperature`,
  `default_top_p`, `default_seed`, `file_prefix` and `line_pause`. An empty value does not override. An empty `Seed` uses `default_seed`.
- **Actors.** `ReferenceAudio` is relative to the project root, ideally 3 seconds or more of only that
  voice. `Reference_Text` is exactly what is said in it. An overriding row replaces everything, including the speed. The emotion of
  the recording carries over to the result, mostly for lines without an `[emotion]`.
- **Speed.** An actor with `Speed` `1.15` speaks 15% faster, and `0.9` slower. Empty is `1`, and 0.5 to 2 is
  allowed. `sox` changes the finished sound without changing the pitch, so it also works with an `[emotion]`.
- **Text.** Markdown markup is removed.
- **Emotions.** `[Whisper] Is anybody there?` speaks the text after the tag with the description of `Whisper` as
  the instruction. Capitals do not matter. Aliases are separated by commas in the `Emotion` column, such as
  `Yell, Yells, Shout`: the first is the real name, and changing a tag to another alias does not make the sound again.
  A name can be used only once per file. An emotion in `lines.md` replaces the one in `base.md` that shares any name with it,
  for all aliases of both.
  A line can have several; its parts are spoken separately and joined. A line with an unknown emotion is not created, its
  existing sound is kept, and the error is shown in red at the end (exit code 1). All other lines are still created.
- **Pauses.** `[pause 3s]` or `[pause 500ms]` adds a silence of up to 60 seconds, which `Speed` does not change. Inside a text
  the emotion before it continues after it. A row with only a pause, with the same `Filename` as the rows around it, is used
  instead of `line_pause` at that place and does not need an actor. A pause that is written wrong is reported like
  an unknown emotion.
- **Emotion model.** A Base model clones but ignores instructions, so lines with an emotion are spoken by
  `Qwen3-TTS-12Hz-1.7B-CustomVoice`, with the voice vector that the 1.7B Base model takes from the `ReferenceAudio`.
  This is not an official feature of `qwen-tts`: `generate_with_emotion` uses its internal functions, so check it when
  updating. The voice can resemble the actor less than in a line without an emotion, and an instruction is not always followed
  well; try another seed or description. `Reference_Text` is not used for these lines.
  Measured with the voice of MC and 5 seeds: a shout instruction raises the pitch clearly, but a whisper instruction
  gives a normal, voiced sound. For a real whisper, add an actor with a whispered `ReferenceAudio` and use no `[emotion]`.
- **Output.** `<file_prefix>_<### title>_<Filename>.flac` next to the `lines.md`, for example
  `voice_holes_convo1_hello1.flac`. The actor is not in the name. Without a `Filename`, the first 3 words of the text are used. The
  `###` title is the last one above the table, inside `## Lines`, and is optional. Names are made lower
  case with underscores, and `_2`, `_3` ... is added when two lines without a `Filename` would get the same name.
  `<name>.flac.gen.conf` next to it records the complete text in `[generated]` (used by `auto_subtitle.sh`), and all
  settings of each line in `[line_1]`, `[line_2]` ...
- **Joining lines.** Rows with the same `Filename` below the same `###` title become one sound, in the order of the
  table, with `line_pause` seconds of silence between them (-5 to 30, default 0.3). With a negative value a line starts
  before the one above it has ended, but never before that one starts. If the voices together get too loud, the whole sound is made softer. The model often adds some silence of its own
  at the start or end of a line, so the real pause can be longer. Changing `line_pause` makes the joined sounds again. Each row keeps its own
  actor, speed, seed and emotions. Changing one row makes the whole sound again, and a row with an unknown emotion
  skips the whole sound. Rows without a `Filename` are never joined.
- **Creating again.** A sound is made when it or its `.conf` is missing, or when an actor, the content of its
  `ReferenceAudio` (`reference_audio_md5`), text, seed, speed, emotion or
  description of the emotion differs from the `.conf`. The old sound is then overwritten. A `.conf` without an md5, from before it was saved, does not notice a
  replaced recording. After changing another setting or a `Reference_Text`,
  delete the sound to make it again. A change that also changes the name gives a new file; the old one is reported,
  not removed.
- **Protecting edited sounds.** A sound with seed `-1` on any of its lines is never created or replaced, also when its text changed
  or its `.conf` is missing. Its file is found by name, so give it a `Filename` to keep the name the same when
  the text changes. The tool stops when another line would get the same name.
- **Use in the game.** Copy the sound to a `voice/` folder and run `tools/parse.sh`.
- **Docker.** The image `backrooms-text-to-speech` is built from `tools/text-to-speech/Dockerfile`, and
  the models are kept in the volume `backrooms-text-to-speech-models`. The project is mounted read only,
  except for the folders with a `lines.md`.
  Remove everything with `docker rmi backrooms-text-to-speech` and
  `docker volume rm backrooms-text-to-speech-models`.
- **Fixed versions.** The base image (digest), all python packages (`tools/text-to-speech/requirements.txt`)
  and the models (`MODEL_REVISIONS` in `synthesize.py`) are pinned, so a rebuild behaves the same. Only the
  Debian package `sox` is not. A `TTS_MODEL` without a pinned version gives a warning.
- **GPU.** `tools/docker_gpu.sh`, which `auto_subtitle.sh` also uses, passes the NVIDIA devices and driver
  libraries to the container itself, so the
  NVIDIA container toolkit is not needed. Without an NVIDIA GPU it runs on the CPU, which is much slower.
- **Environment.** `TTS_MODEL` selects another Base model (default `Qwen/Qwen3-TTS-12Hz-1.7B-Base`, the
  `0.6B` one needs less memory, but does not work with emotions).

## 4. Building

Copied from [AGENTS.md](../../../AGENTS.md).

Linux:

```bash
mkdir -p ./build/debug/linux 2>/dev/null
godot --path . --export-debug "Linux" ./build/debug/linux/backgrooms-explorer.x86_64
```

Windows (the `New-Item` line is PowerShell):

```bash
New-Item -ItemType Directory -Force ./build/debug/windows
godot --path . --export-release "Windows Desktop" ./build/debug/windows/backgrooms-explorer.exe
```

Output layout:

```
build/
  debug/
    linux/backgrooms-explorer.x86_64
    windows/backgrooms-explorer.exe
```

`build/` is build output and is not committed (see the folder map in
[../README.md](../README.md), section 6).

- unclear: there is no `export_presets.cfg` in the repository, so the preset names `"Linux"` and
  `"Windows Desktop"` must be configured locally in the Godot editor before these commands work.
  Also note the filename typo `backgrooms-explorer` and that the Windows command uses
  `--export-release` while the path says `build/debug/` - both are reproduced here exactly as they
  appear in AGENTS.md.


```bash
godot --headless --path . -s scenes/lvl_0/tests/test_map_gen.gd
```

On success it opens the produced image with `xdg-open scenes/lvl_0/tests/result.png`, otherwise it
prints `Godot failed`. After the first run it optionally watches the source: if `inotifywait`
(package `inotify-tools`) is available it loops on
`inotifywait -e modify scenes/lvl_0/map_generator.gd` and re-runs the test on every change; if not,
it prints a hint to install it. The watcher is a convenience only - the single `godot --headless`
line above is the test.

**SceneTree scripts.** `-s` (`--script`) runs a script that `extends SceneTree` with no main scene
and no window. The whole test lives in `_init()`, and the script must call `quit(<exit code>)`
itself. `scenes/lvl_0/tests/test_map_gen.gd` does exactly that: it `load()`s
`res://scenes/lvl_0/map_generator.gd`, instantiates it, calls `generate_map_image(256, 256, 8, -128, -128)` (region [-128,-128] to [128,128]), saves
`res://scenes/lvl_0/tests/result.png`, and `quit(0)` (or `quit(1)` when the script fails to load).
Note the assertion is visual - a human looks at `result.png`; nothing fails the run on a bad map.

To add a new headless test:

1. Create `scenes/<scene>/tests/test_<thing>.gd` with the `[AI-DOC]` header
   (`## spec:` pointing at the system or level spec it covers) and `extends SceneTree`.
2. Do the work in `func _init() -> void:`; `load()` the script under test rather than `preload()`
   (project rule), `push_error(...)` on every failure, and end with `quit(0)` / `quit(1)`.
3. Write any artefact next to the script, e.g. `res://scenes/<scene>/tests/result.png`.
4. Add `scenes/<scene>/tests/test_<thing>.sh` calling
   `godot --headless --path . -s scenes/<scene>/tests/test_<thing>.gd`, following the
   `run_test` shape of `test_map_gen.sh`.
5. Run `tools/static_check.sh scenes/<scene>/tests/test_<thing>.gd` before you call it done.

## 6. Known gaps

- **No CI.** No workflow files; nothing runs `static_check.sh`, `parse.sh` or a build automatically
  on push or pull request.
- **No automated test runner.** The remaining project test is invoked by its shell script and is
  discovered only by knowing where to look (`scenes/lvl_0/tests/`). There is no aggregate "run
  everything" entry point or pass/fail summary.
- **No unit test framework.** No GUT, no gdUnit, no assertions - `test_map_gen.gd` verifies nothing
  programmatically, it just produces an image for a human to inspect. None of `UtilsMath`,
  `UtilsNode`, `PlayerSubtitles` or `LevelTransition` has a test.
- **No formatter.** No gdformat / gdlint configuration; style is kept by convention only
  (see [../CONVENTIONS.md](../CONVENTIONS.md)).
- `static_check.sh` edits `project.godot` in place and relies on an `EXIT` trap to restore it.
- The single-file branch of `static_check.sh` always exits `0`, so it cannot be used as a CI gate
  as written.
- No export presets are committed, so the build commands are not reproducible on a fresh clone
  (section 4).

## 7. Related

- [../CONVENTIONS.md](../CONVENTIONS.md) - the coding rules the warning configuration enforces
- [./audio.md](./audio.md) - the voice pipeline that `parse.sh` feeds
- [./map_generation.md](./map_generation.md) - what `test_map_gen.gd` exercises
