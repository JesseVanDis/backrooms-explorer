"""Turns the lines of every lines.md into .flac files with Qwen3-TTS.

Runs inside the docker container that is started by tools/text-to-speech.sh.
spec: docs/ai/systems/tooling.md
"""

import argparse
import configparser
import contextlib
import functools
import gc
import hashlib
import io
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path
from typing import NamedTuple, NoReturn

KNOWN_SETTINGS = {"language", "default_temperature", "default_top_p", "default_seed", "file_prefix", "line_pause"}

# The exact version of each model, because a new upload would change how all voices sound.
MODEL_REVISIONS = {
    "Qwen/Qwen3-TTS-12Hz-1.7B-Base": "fd4b254389122332181a7c3db7f27e918eec64e3",
    "Qwen/Qwen3-TTS-12Hz-0.6B-Base": "5d83992436eae1d760afd27aff78a71d676296fc",
    "Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice": "0c0e3051f131929182e2c023b9537f8b1c68adfe",
}

# Speaks the lines with an [emotion], because the Base models can clone a voice but ignore instructions.
EMOTION_MODEL = "Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice"

# Tells text-to-speech.sh that the errors were already shown, and that all other lines were created.
EXIT_CODE_UNKNOWN_EMOTION = 3

# This seed marks a sound that was edited by hand, which must never be replaced.
PROTECTED_SEED = -1

# Outside of this range a voice does not sound natural anymore, so it is most likely a typing mistake.
MINIMUM_SPEED = 0.5
MAXIMUM_SPEED = 2.0

# Seconds of silence between the lines that are joined in one sound, when there is no line_pause setting.
DEFAULT_LINE_PAUSE = "0.3"
# Anything outside of this range is most likely a typing mistake, such as milliseconds instead of seconds.
# With a negative pause, a line starts before the line above it has ended.
MINIMUM_LINE_PAUSE = -5.0
MAXIMUM_LINE_PAUSE = 30.0

# The longest [pause 3s] in a text. Longer is most likely a typing mistake too.
MAXIMUM_PAUSE_TAG = 60.0

# Used for the file name of a line that has no Filename.
WORDS_IN_NAME = 3

# The model produces 12.5 audio tokens per second.
TOKENS_PER_SECOND = 12.5


class Row(NamedTuple):
    line_number: int
    subtitle: str
    cells: dict[str, str]


class Voice(NamedTuple):
    reference_audio: str
    reference_text: str
    speed: float


class Emotion(NamedTuple):
    name: str
    description: str


# A part of a line that is spoken with one emotion. Without an emotion for the text before the first tag.
class Segment(NamedTuple):
    emotion: Emotion | None
    text: str


# A silence that is written in the text as [pause 3s].
class Pause(NamedTuple):
    seconds: float


class Line(NamedTuple):
    actor: str
    text: str
    segments: tuple[Segment | Pause, ...]
    seed: int
    voice: Voice
    reference_audio_md5: str
    language: str
    temperature: float
    top_p: float


# One sound file. Has several lines when these have the same Filename, such as a conversation.
class Sound(NamedTuple):
    output_file: Path
    lines: tuple[Line, ...]
    line_pause: float


# Keeps every fatal error in one format, without a python stack trace.
def fail(message: str) -> NoReturn:
    sys.exit(f"Error: {message}")


# Splits only on unescaped pipes, so a text can still contain a pipe as '\|'.
def split_row(row: str) -> list[str]:
    row = re.sub(r"(?<!\\)\|$", "", row.strip().removeprefix("|"))
    return [cell.strip().replace("\\|", "|") for cell in re.split(r"(?<!\\)\|", row)]


# Lets 'ReferenceAudio', 'Reference_Text' and 'reference text' all be written the way the user likes.
def column_key(name: str) -> str:
    return re.sub(r"[\W_]+", "", name).casefold()


# Markdown markup would otherwise be read out loud. An [emotion] is removed as well, because it is not
# spoken but given to the model as a separate instruction.
def clean_text(text: str) -> str:
    text = re.sub(r"<br\s*/?>", " ", text)
    text = re.sub(r"\[[^\]]*\]", " ", text)
    text = re.sub(r"[*`]", "", text)
    return " ".join(text.split())


# Names are compared without markup and capitals, so '**MC**' and 'mc' are the same actor.
def actor_key(name: str) -> str:
    return clean_text(name).casefold()


# Reads the tables below the header '## <section>'. Each row remembers the '### <subtitle>' it is below,
# because that becomes a part of the file name. Everything else in the file is ignored, so it can
# also contain notes. Columns are found by name, because base.md and lines.md can have extra ones.
def read_section(markdown_file: Path, section: str, required_columns: list[str]) -> list[Row]:
    rows: list[Row] = []
    header: list[str] = []
    rows_in_table = 0
    is_in_section = False
    subtitle = ""
    for line_number, line in enumerate(markdown_file.read_text(encoding="utf-8-sig").splitlines(), start=1):
        title = re.fullmatch(r"(#{1,3})\s+(.*?)[\s#]*", line)
        if title and title[1] == "###":
            subtitle = title[2]
        elif title:
            is_in_section = title[2].casefold() == section.casefold()
            subtitle = ""
        if not is_in_section or not line.strip().startswith("|"):
            rows_in_table = 0
            continue
        rows_in_table += 1
        cells = split_row(line)
        if rows_in_table == 1:
            header = [column_key(cell) for cell in cells]
            missing = [name for name in required_columns if column_key(name) not in header]
            if missing:
                fail(f"{markdown_file}:{line_number}: the '{section}' table has no column {', '.join(missing)}.")
            continue
        if rows_in_table == 2:
            if not all(re.fullmatch(r":?-+:?", cell) for cell in cells):
                fail(f"{markdown_file}:{line_number}: this should be the |---|---| line below the header.")
            continue
        if any(cells[len(header):]):
            fail(f"{markdown_file}:{line_number}: more columns than the header has (write a pipe inside a text as \\|).")
        padded = cells + [""] * (len(header) - len(cells))
        if any(padded):
            rows.append(Row(line_number, subtitle, dict(zip(header, padded))))
    return rows


# Only returns the settings that have a value, so an empty one in lines.md does not override base.md.
def read_settings(markdown_file: Path) -> dict[str, str]:
    settings: dict[str, str] = {}
    for row in read_section(markdown_file, "Settings", ["Setting", "Value"]):
        name = row.cells["setting"].strip("`").casefold()
        if name not in KNOWN_SETTINGS:
            fail(f"{markdown_file}:{row.line_number}: unknown setting '{name}'. Known settings: {', '.join(sorted(KNOWN_SETTINGS))}.")
        if row.cells["value"]:
            settings[name] = row.cells["value"].strip("`")
    return settings


# Rows without a recording are left out, so these do not override the actor of base.md. The recording
# and its text always come from the same row, because the text has to match what is said in it. The speed
# comes from that row too, because it depends on how fast the recording is.
def read_actors(markdown_file: Path) -> dict[str, Voice]:
    return {
        actor_key(row.cells["actor"]): Voice(
            row.cells["referenceaudio"].strip("`"),
            row.cells["referencetext"],
            to_speed(row.cells.get("speed", ""), f"{markdown_file}:{row.line_number}: the speed"),
        )
        for row in read_section(markdown_file, "Actors", ["Actor", "ReferenceAudio", "Reference_Text"])
        if row.cells["referenceaudio"]
    }


# Every name in 'Yell, Yells' refers to the same emotion, so a tag can be written the way that reads best.
# The first one is its real name, so using another alias in a line does not make the sound again.
# Rows without a description are left out, so these do not override the emotion of base.md.
def read_emotions(markdown_file: Path) -> dict[str, Emotion]:
    emotions: dict[str, Emotion] = {}
    for row in read_section(markdown_file, "Emotions", ["Emotion", "Description"]):
        names = [clean_text(name) for name in row.cells["emotion"].split(",") if clean_text(name)]
        if not names or not row.cells["description"]:
            continue
        emotion = Emotion(names[0], clean_text(row.cells["description"]))
        for name in names:
            # Otherwise it would be a guess which of the two descriptions is meant.
            if emotions.get(actor_key(name), emotion) is not emotion:
                fail(f"{markdown_file}:{row.line_number}: emotion '{name}' is already used by '{emotions[actor_key(name)].name}'.")
            emotions[actor_key(name)] = emotion
    return emotions


# An emotion of lines.md replaces the one of base.md that shares a name with it, including the aliases
# that lines.md does not repeat. Those would otherwise still use the old description.
def merge_emotions(base: dict[str, Emotion], overrides: dict[str, Emotion]) -> dict[str, Emotion]:
    replacements = {base[key]: emotion for key, emotion in overrides.items() if key in base}
    return {key: replacements.get(emotion, emotion) for key, emotion in base.items()} | overrides


# Lists the aliases too, so the error about an unknown emotion shows everything that can be used.
def describe_emotions(emotions: dict[str, Emotion]) -> str:
    aliases: dict[Emotion, list[str]] = {}
    for key, emotion in emotions.items():
        names = aliases.setdefault(emotion, [])
        if key != actor_key(emotion.name):
            names.append(key)
    return ", ".join(f"{emotion.name} ({', '.join(names)})" if names else emotion.name for emotion, names in aliases.items()) or "none"


# Reads 'pause 3s', 'pause 0.5s' and 'pause 500ms'. Nothing for all other tags, which are emotions.
def to_pause(tag: str) -> Pause | None:
    match = re.fullmatch(r"pause\s*(\d+(?:\.\d+)?)\s*(ms|s)?", actor_key(tag))
    if not match:
        return None
    seconds = float(match[1]) / (1000 if match[2] == "ms" else 1)
    return Pause(seconds) if seconds <= MAXIMUM_PAUSE_TAG else None


# An instruction applies to everything the model says at once, so a line is split at every [emotion] and
# the parts are spoken separately. A [pause 3s] splits it too, but the emotion continues after it. Also
# returns the names that are not in an 'Emotions' table and are not a correct pause.
def split_emotions(text: str, emotions: dict[str, Emotion]) -> tuple[tuple[Segment | Pause, ...], list[str]]:
    segments: list[Segment | Pause] = []
    unknown_names: list[str] = []
    emotion: Emotion | None = None
    # The parts are alternately a text and the name of the emotion of the text after it.
    for index, part in enumerate(re.split(r"\[([^\]]*)\]", text)):
        pause = to_pause(part) if index % 2 == 1 else None
        if pause:
            segments.append(pause)
        elif index % 2 == 1:
            emotion = emotions.get(actor_key(part))
            if emotion is None:
                unknown_names.append(part)
        elif clean_text(part):
            segments.append(Segment(emotion, clean_text(part)))
    return tuple(segments), unknown_names


# Names the place of a wrong number, since it can come from several files.
def to_number(value: str, number_type: type, description: str) -> int | float:
    try:
        return number_type(value)
    except ValueError:
        fail(f"{description} should be a number, but is '{value}'.")


# The Speed column is optional, so an actor without a speed keeps the speed of the model.
def to_speed(value: str, description: str) -> float:
    speed = float(to_number(value or "1", float, description))
    if not MINIMUM_SPEED <= speed <= MAXIMUM_SPEED:
        fail(f"{description} should be from {MINIMUM_SPEED} to {MAXIMUM_SPEED}, where 1 is normal, but is '{value}'.")
    return speed


# Checked up front, because a wrong pause would otherwise only fail after all lines are spoken.
def to_line_pause(value: str, description: str) -> float:
    line_pause = float(to_number(value, float, description))
    if not MINIMUM_LINE_PAUSE <= line_pause <= MAXIMUM_LINE_PAUSE:
        fail(f"{description} should be from {MINIMUM_LINE_PAUSE:g} to {MAXIMUM_LINE_PAUSE:g} seconds, but is '{value}'.")
    return line_pause


# Makes a part of a file name safe, and joins the parts the same with or without a '_' at the end.
def name_part(text: str) -> str:
    return re.sub(r"[\W_]+", "_", text.lower().replace("'", "").replace("\u2019", "")).strip("_")


# Lines that share this name become one sound. Empty without a Filename, because lines that only start with
# the same words do not belong together.
def chosen_name_of(row: Row) -> str:
    return name_part(clean_text(row.cells.get("filename", "")).removesuffix(".flac"))


# Follows the names of the other recordings, such as voice_holes_convo1_hello1. The actor is not a part of
# it, because one sound can have several actors.
def base_name_of(row: Row, file_prefix: str) -> str:
    first_words = "_".join(name_part(clean_text(row.cells["text"])).split("_")[:WORDS_IN_NAME])
    parts = [name_part(file_prefix), name_part(row.subtitle), chosen_name_of(row) or first_words]
    return "_".join(part for part in parts if part)


# Lines can start with the same words, so a number is added when another line of the same lines.md
# already uses the name.
def output_name(base_name: str, used_names: set[str]) -> str:
    name = base_name
    number = 2
    while name in used_names:
        name = f"{base_name}_{number}"
        number += 1
    used_names.add(name)
    return f"{name}.flac"


# The .conf file next to a sound file, which remembers what the sound file was made from.
def generated_config_file(output_file: Path) -> Path:
    return output_file.with_name(f"{output_file.name}.gen.conf")


# Skips the pauses, because the model only has to speak the other parts. Empty for a line with only a pause.
def spoken_segments(line: Line) -> list[Segment]:
    return [part for part in line.segments if isinstance(part, Segment)]


# The text including its emotions and pauses, to notice in the .conf file that only one of those was changed.
def emotion_text(line: Line) -> str:
    parts: list[str] = []
    for part in line.segments:
        if isinstance(part, Pause):
            parts.append(f"[pause {part.seconds:g}s]")
        else:
            parts.append(f"[{part.emotion.name}] {part.text}" if part.emotion else part.text)
    return " ".join(parts)


# The descriptions are remembered too, because improving one should make its lines again.
def emotion_instructions(line: Line) -> str:
    return " | ".join(part.emotion.description for part in spoken_segments(line) if part.emotion)


# Decides which model speaks the line. One model speaks the whole line, so the voice stays the same in it.
def has_emotion(line: Line) -> bool:
    return any(part.emotion for part in spoken_segments(line))


# Shows whether a recording was replaced by another one with the same name. Remembered while the script
# runs, because many lines use the same recording.
@functools.lru_cache(maxsize=None)
def md5_of_file(file: Path) -> str:
    return hashlib.md5(file.read_bytes(), usedforsecurity=False).hexdigest()


# Everything that makes a sound again when it is changed. Written to and compared with the .conf file by
# the same function, so these can not differ. The actor is included because the file name does not show it.
def compared_settings(line: Line) -> dict[str, str]:
    return {
        "actor": line.actor,
        "text": emotion_text(line),
        "seed": str(line.seed),
        "speed": str(line.voice.speed),
        "emotion_instructions": emotion_instructions(line),
        "reference_audio_md5": line.reference_audio_md5,
    }


# Compares with the .conf file, because the name of the sound file does not show what is in it. A missing
# or damaged .conf file counts as changed, as it is then unknown what was made.
def is_up_to_date(sound: Sound) -> bool:
    config_file = generated_config_file(sound.output_file)
    if not sound.output_file.exists() or not config_file.exists():
        return False
    config = configparser.ConfigParser(interpolation=None)
    try:
        config.read_string(config_file.read_text(encoding="utf-8"))
    except (configparser.Error, UnicodeDecodeError):
        return False
    # Only matters when there is something to join. Sounds from before this setting existed have the default.
    old_line_pause = config.get("generated", "line_pause", fallback=str(float(DEFAULT_LINE_PAUSE)))
    if len(sound.lines) > 1 and old_line_pause != str(sound.line_pause):
        return False
    # Also notices that a line was added, removed or moved.
    expected_sections = ["generated"] + [f"line_{number}" for number in range(1, len(sound.lines) + 1)]
    return config.sections() == expected_sections and all(
        # Sounds from before the md5 was saved are kept, as it is unknown which recording these were made from.
        config.get(section, name, fallback=value if name == "reference_audio_md5" else None) == value
        for section, line in zip(expected_sections[1:], sound.lines)
        for name, value in compared_settings(line).items()
    )


# Only the compared_settings and line_pause are compared later. The rest is there to be able to make the same sound again.
# The complete text is in [generated], because tools/auto_subtitle.sh reads it there.
def write_generated_config(sound: Sound, model_name: str, duration: float) -> None:
    config = configparser.ConfigParser(interpolation=None)
    config["generated"] = {
        "text": " ".join(line.text for line in sound.lines if line.text),
        "line_pause": str(sound.line_pause),
        "duration_seconds": f"{duration:.2f}",
        "generated_at": datetime.now().astimezone().isoformat(timespec="seconds"),
    }
    for number, line in enumerate(sound.lines, start=1):
        config[f"line_{number}"] = compared_settings(line) | {
            "language": line.language,
            "temperature": str(line.temperature),
            "top_p": str(line.top_p),
            "reference_audio": line.voice.reference_audio,
            "reference_text": line.voice.reference_text,
            "model": f"{EMOTION_MODEL} with the voice from {model_name}" if has_emotion(line) else model_name,
        }
    with generated_config_file(sound.output_file).open("w", encoding="utf-8") as file:
        file.write("# Written by tools/text-to-speech.sh. The sound is made again when an actor, recording, text, seed, speed, emotion or line_pause changes.\n")
        config.write(file)


# Points out sounds of lines that were changed or removed. These are not deleted, as it could be a take
# that is still wanted.
def report_unused_files(lines_files: list[Path], used_files: list[Path]) -> None:
    used = {generated_config_file(file) for file in used_files}
    for lines_file in lines_files:
        for config_file in sorted(lines_file.parent.glob("*.gen.conf")):
            if config_file not in used:
                name = config_file.name.removesuffix(".gen.conf")
                print(f"Note: {config_file.parent / name} does not belong to a line in {lines_file.name} anymore.")


# Checks a whole lines.md up front, because loading the model first takes a while. Also returns the files
# of the protected and the skipped sounds, which are not made, and the errors about unknown emotions. Those
# are returned instead of stopping, because all other sounds can still be made.
def read_sounds(lines_file: Path, base_file: Path) -> tuple[list[Sound], list[Path], list[Path], list[str]]:
    settings = read_settings(base_file) | read_settings(lines_file)
    actors = read_actors(base_file) | read_actors(lines_file)
    emotions = merge_emotions(read_emotions(base_file), read_emotions(lines_file))
    temperature = to_number(settings.get("default_temperature", "0.9"), float, f"default_temperature of {lines_file}")
    top_p = to_number(settings.get("default_top_p", "1.0"), float, f"default_top_p of {lines_file}")

    line_pause = to_line_pause(settings.get("line_pause", DEFAULT_LINE_PAUSE), f"line_pause of {lines_file}")
    file_prefix = settings.get("file_prefix", "")

    rows: list[tuple[Row, int]] = []
    for row in read_section(lines_file, "Lines", ["Actor", "Text"]):
        seed = row.cells.get("seed") or settings.get("default_seed", "1")
        rows.append((row, int(to_number(seed, int, f"{lines_file}:{row.line_number}: the seed"))))

    # Collected before the other lines get a name, so none of those can get the name of a protected file.
    protected_names = {base_name_of(row, file_prefix) for row, seed in rows if seed == PROTECTED_SEED}
    protected_chosen_names = {
        base_name_of(row, file_prefix) for row, seed in rows if seed == PROTECTED_SEED and chosen_name_of(row)
    }
    protected_files = [lines_file.parent / f"{name}.flac" for name in sorted(protected_names)]
    for file in protected_files:
        if not file.exists():
            print(f"Warning: {file} does not exist, and is not created because its seed is {PROTECTED_SEED}.")

    lines_of_file: dict[Path, list[Line]] = {}
    skipped_files: list[Path] = []
    errors: list[str] = []
    # Includes every Filename, so a line without one is never mixed into the sound of another line.
    used_names = protected_names | {base_name_of(row, file_prefix) for row, _ in rows if chosen_name_of(row)}
    seen: set[tuple[str, str, tuple[Segment | Pause, ...], int]] = set()
    for row, seed in rows:
        base_name = base_name_of(row, file_prefix)
        # One protected line protects the whole file, because an edited file can not be made again in parts.
        if seed == PROTECTED_SEED or (chosen_name_of(row) and base_name in protected_chosen_names):
            continue
        place = f"{lines_file}:{row.line_number}"
        actor = clean_text(row.cells["actor"])
        text = clean_text(row.cells["text"])
        segments, unknown_names = split_emotions(row.cells["text"], emotions)
        if not segments and not unknown_names:
            print(f"Warning: {place}: no text to speak, skipping it.")
            continue
        # A row with only a pause does not need an actor.
        if text and actor_key(actor) not in actors:
            fail(f"{place}: actor '{actor}' has no ReferenceAudio in the Actors of {base_file.name} or {lines_file.name}.")
        # Without a voice when nothing is spoken, so changing that actor does not make the sound again.
        voice = actors[actor_key(actor)] if text else Voice("", "", 1.0)
        if text and not Path(voice.reference_audio).is_file():
            fail(f"{place}: the ReferenceAudio of '{actor}' does not exist in the project: {voice.reference_audio}")
        # Numbering these would be a guess about which of the two files was edited.
        if base_name in protected_names:
            fail(f"{place}: gets the same name as a line with seed {PROTECTED_SEED}: {base_name}.flac. Give one of them another Filename.")
        if chosen_name_of(row):
            output_file = lines_file.parent / f"{base_name}.flac"
        else:
            # A line that is in the same table twice only has to be made once. With a Filename it is
            # repeated in the sound instead.
            line_key = (row.subtitle, actor_key(actor), segments, seed)
            if line_key in seen and not unknown_names:
                continue
            seen.add(line_key)
            output_file = lines_file.parent / output_name(base_name, used_names)
        # Not made without the emotion, because that could replace a good sound by a wrong one.
        if unknown_names:
            skipped_files.append(output_file)
            for name in unknown_names:
                if actor_key(name).startswith("pause"):
                    errors.append(f"{place}: [{name}] is not a correct pause, so {output_file.name} is not created. Write it as [pause 3s] or [pause 500ms], up to {MAXIMUM_PAUSE_TAG:g} seconds.")
                    continue
                errors.append(f"{place}: emotion [{name}] does not exist, so {output_file.name} is not created. Known emotions: {describe_emotions(emotions)}.")
            continue
        lines_of_file.setdefault(output_file, []).append(Line(
            actor=actor if text else "",
            text=text,
            segments=segments,
            seed=seed,
            voice=voice,
            reference_audio_md5=md5_of_file(Path(voice.reference_audio)) if text else "",
            language=settings.get("language", "Auto"),
            temperature=temperature,
            top_p=top_p,
        ))
    if not rows:
        print(f"Warning: {lines_file} has no lines below a '## Lines' header.")
    # A sound with one wrong line is skipped completely, as it would otherwise miss a part.
    sounds: list[Sound] = []
    for file, lines in lines_of_file.items():
        if file in skipped_files:
            continue
        if not any(line.text for line in lines):
            print(f"Warning: {file} would only have a pause, skipping it. Give the pause the same Filename as the lines around it.")
            continue
        sounds.append(Sound(file, tuple(lines), line_pause))
    return sounds, protected_files, list(dict.fromkeys(skipped_files)), errors


# A short line sometimes makes the model babble on without end, so the length is limited to far
# more than the text needs.
def maximum_tokens(text: str) -> int:
    return min(2048, int((10 + len(text) * 0.3) * TOKENS_PER_SECOND))


# The package prints a warning about flash-attn when it is imported, but that is only about its 25Hz
# tokenizer, which is not used here. Everything else it prints is still shown.
def import_qwen_model() -> type:
    output = io.StringIO()
    try:
        with contextlib.redirect_stdout(output):
            from qwen_tts import Qwen3TTSModel
    finally:
        other_output = re.sub(r"\*+\nWarning: flash-attn is not installed\..*\n\*+", "", output.getvalue()).strip()
        if other_output:
            print(other_output)
    return Qwen3TTSModel


# Only looks at the two big files, as this is only used to show whether a download is going to happen.
def is_downloaded(model_name: str) -> bool:
    from huggingface_hub import try_to_load_from_cache

    return all(
        isinstance(try_to_load_from_cache(model_name, file, revision=MODEL_REVISIONS.get(model_name)), str)
        for file in ("model.safetensors", "speech_tokenizer/model.safetensors")
    )


# Shared by the Base model and the model for emotions, so both are pinned and loaded the same way.
def load_model(qwen_model: type, model_name: str) -> object:
    import torch
    from huggingface_hub import snapshot_download
    from huggingface_hub.utils import disable_progress_bars, enable_progress_bars

    has_gpu = torch.cuda.is_available()
    # The progress bar also appears when there is nothing to download, which looks like a new download.
    if is_downloaded(model_name):
        disable_progress_bars()
        print(f"Loading {model_name} (already downloaded) ...")
    else:
        enable_progress_bars()
        print(f"Downloading {model_name}, several GB. This is only needed once ...")
    if model_name not in MODEL_REVISIONS:
        print(f"Warning: {model_name} has no fixed version in synthesize.py, using the latest one.")
    # Downloaded separately, so the fixed version applies to every part of the model. An exact version
    # that was downloaded before is used without internet.
    model_folder = snapshot_download(model_name, revision=MODEL_REVISIONS.get(model_name))
    return qwen_model.from_pretrained(
        model_folder,
        device_map="cuda:0" if has_gpu else "cpu",
        dtype=torch.bfloat16 if has_gpu else torch.float32,
        attn_implementation="sdpa",
    )


# Speaks a text in a cloned voice while following an instruction. The qwen-tts package has no function for
# that: generate_voice_clone has no instruction, and generate_custom_voice only knows built-in voices. The
# model below those functions accepts both, so this does what they do with the parts combined. It uses
# internal functions of the package, so check this when updating qwen-tts.
def generate_with_emotion(model: object, segment: Segment, speaker: object, line: Line, token_limit: int) -> tuple[object, int]:
    instruction = None
    if segment.emotion:
        instruction = model._tokenize_texts([model._build_instruct_text(segment.emotion.description)])[0]
    codes, _ = model.model.generate(
        input_ids=model._tokenize_texts([model._build_assistant_text(segment.text)]),
        instruct_ids=[instruction],
        # Only the sound of the voice is used and not the recording itself, as that would copy its emotion.
        voice_clone_prompt={
            "ref_code": [None],
            "ref_spk_embedding": [speaker],
            "x_vector_only_mode": [True],
            "icl_mode": [False],
        },
        languages=[line.language],
        non_streaming_mode=True,
        **model._merge_generate_kwargs(max_new_tokens=token_limit, temperature=line.temperature, top_p=line.top_p),
    )
    waves, sample_rate = model.model.speech_tokenizer.decode([{"audio_codes": codes[0]}])
    return waves[0], sample_rate


# The model has no reliable setting for speed, so the finished sound is changed instead. sox keeps the pitch
# the same, where playing it faster would also make the voice higher.
def change_speed(wave: object, sample_rate: int, speed: float) -> object:
    import numpy

    if speed == 1.0:
        return wave
    sound_format = ["-t", "f32", "-r", str(sample_rate), "-c", "1"]
    # -s selects the settings of sox that are meant for speech.
    result = subprocess.run(
        ["sox", *sound_format, "-", *sound_format, "-", "tempo", "-s", str(speed)],
        input=numpy.asarray(wave, dtype=numpy.float32).tobytes(),
        capture_output=True,
    )
    if result.returncode != 0 or not result.stdout:
        fail(f"sox could not change the speed: {result.stderr.decode(errors='replace').strip()}")
    return numpy.frombuffer(result.stdout, dtype=numpy.float32)


# Joins the lines of a sound, each with its own pause before it. A negative pause lets the actors interrupt
# each other, so the lines are added together at their own position instead of being placed after each other.
def join_waves(waves: list[object], pauses: list[float], end_pause: float, sample_rate: int) -> object:
    import numpy

    starts: list[int] = []
    previous_start = 0
    previous_end = 0
    for wave, pause in zip(waves, pauses):
        # Never before the start of the line above it, because short lines would then change order.
        previous_start = max(previous_start, previous_end + round(pause * sample_rate))
        previous_end = previous_start + len(wave)
        starts.append(previous_start)
    length = max(start + len(wave) for start, wave in zip(starts, waves)) + round(end_pause * sample_rate)
    joined = numpy.zeros(length, dtype=numpy.float32)
    for start, wave in zip(starts, waves):
        joined[start:start + len(wave)] += wave
    # Two voices at once can be louder than a sound file allows, which would be heard as crackling.
    return joined / max(1.0, float(numpy.abs(joined).max()))


# Gives the pause before each spoken line, and the one after the last line. A row with only a [pause 3s]
# replaces the line_pause, so the silence is exactly as long as what is written there.
def pauses_of(sound: Sound) -> tuple[list[float], float]:
    pauses: list[float] = []
    written_pause: float | None = None
    for line in sound.lines:
        if line.text:
            line_pause = sound.line_pause if pauses else 0.0
            pauses.append(line_pause if written_pause is None else written_pause)
            written_pause = None
        else:
            written_pause = (written_pause or 0.0) + sum(part.seconds for part in line.segments)
    return pauses, written_pause or 0.0


# Joins the parts of one line. The speed only changes the spoken parts, so a pause keeps its length.
def make_line_wave(line: Line, spoken_waves: list[object], sample_rate: int) -> object:
    import numpy

    remaining_waves = iter(spoken_waves)
    parts: list[object] = []
    for part in line.segments:
        if isinstance(part, Pause):
            parts.append(numpy.zeros(round(part.seconds * sample_rate), dtype=numpy.float32))
        else:
            parts.append(change_speed(next(remaining_waves), sample_rate, line.voice.speed))
    return numpy.concatenate(parts)


# Writes the sound and its .conf file in an order that never leaves a wrong combination behind.
def save_sound(sound: Sound, waves: list[object], sample_rate: int, model_name: str) -> None:
    import soundfile

    pauses, end_pause = pauses_of(sound)
    complete_wave = join_waves(waves, pauses, end_pause, sample_rate)
    # Renamed when complete, because a half written file would count as finished on the next run.
    partial_file = sound.output_file.with_suffix(".partial")
    soundfile.write(partial_file, complete_wave, sample_rate, format="FLAC")
    duration = len(complete_wave) / sample_rate
    # The old .conf file goes first, so it can never describe a sound that it does not belong to.
    generated_config_file(sound.output_file).unlink(missing_ok=True)
    partial_file.rename(sound.output_file)
    write_generated_config(sound, model_name, duration)
    print(f"    {sound.output_file} ({duration:.1f}s, {len(sound.lines)} line(s))")


# Without this check, a sound that was cut off would only be noticed by listening to it.
def warn_if_cut_off(wave: object, sample_rate: int, token_limit: int) -> None:
    if len(wave) / sample_rate >= (token_limit - 2) / TOKENS_PER_SECOND:
        print("    Warning: this line did not end by itself and is cut off. Try another seed.")


# The heavy imports are in here, so mistakes in the .md files are reported immediately.
def synthesize(sounds: list[Sound], model_name: str) -> None:
    import torch

    # All lines of one model are spoken after each other, because loading a model takes long. The lines of
    # one sound can need both models, so its waves are kept until the last one is there.
    places = [(sound, index) for sound in sounds for index, line in enumerate(sound.lines) if line.text]
    plain_places = [(sound, index) for sound, index in places if not has_emotion(sound.lines[index])]
    emotion_places = [(sound, index) for sound, index in places if has_emotion(sound.lines[index])]
    waves_of_file: dict[Path, dict[int, object]] = {sound.output_file: {} for sound in sounds}

    # Saves a sound as soon as possible, so stopping the script does not lose the finished ones.
    def add_wave(sound: Sound, index: int, wave: object, sample_rate: int) -> None:
        waves = waves_of_file[sound.output_file]
        waves[index] = wave
        if len(waves) == sum(1 for line in sound.lines if line.text):
            save_sound(sound, [waves[number] for number in sorted(waves)], sample_rate, model_name)
            waves.clear()

    # The voice of a 0.6B model has another size, which the 1.7B model for emotions can not use.
    if emotion_places and "0.6B" in model_name:
        fail(f"lines with an [emotion] need a 1.7B Base model, but TTS_MODEL is {model_name}.")

    qwen_model = import_qwen_model()
    if not torch.cuda.is_available():
        print("Warning: no usable NVIDIA GPU, running on the CPU. This is a lot slower.")
    model = load_model(qwen_model, model_name)

    # Made once per voice, since it is the same for all of its lines.
    prompts = {
        voice: model.create_voice_clone_prompt(
            ref_audio=voice.reference_audio,
            ref_text=voice.reference_text or None,
            x_vector_only_mode=not voice.reference_text,
        )
        for voice in {sound.lines[index].voice for sound, index in places}
    }

    for number, (sound, index) in enumerate(plain_places, start=1):
        line = sound.lines[index]
        print(f"[{number}/{len(places)}] {line.actor}: {emotion_text(line)}")
        # Set per line, so a line does not depend on the lines before it.
        torch.manual_seed(line.seed)
        parts: list[object] = []
        for segment in spoken_segments(line):
            token_limit = maximum_tokens(segment.text)
            waves, sample_rate = model.generate_voice_clone(
                text=segment.text,
                language=line.language,
                voice_clone_prompt=prompts[line.voice],
                max_new_tokens=token_limit,
                temperature=line.temperature,
                top_p=line.top_p,
            )
            warn_if_cut_off(waves[0], sample_rate, token_limit)
            parts.append(waves[0])
        add_wave(sound, index, make_line_wave(line, parts, sample_rate), sample_rate)

    if not emotion_places:
        return
    # Removed first, so both models never have to fit in the memory together.
    del model
    gc.collect()
    torch.cuda.empty_cache()
    model = load_model(qwen_model, EMOTION_MODEL)
    for number, (sound, index) in enumerate(emotion_places, start=len(plain_places) + 1):
        line = sound.lines[index]
        print(f"[{number}/{len(places)}] {line.actor}: {emotion_text(line)}")
        torch.manual_seed(line.seed)
        parts = []
        for segment in spoken_segments(line):
            token_limit = maximum_tokens(segment.text)
            wave, sample_rate = generate_with_emotion(
                model, segment, prompts[line.voice][0].ref_spk_embedding, line, token_limit
            )
            warn_if_cut_off(wave, sample_rate, token_limit)
            parts.append(wave)
        add_wave(sound, index, make_line_wave(line, parts, sample_rate), sample_rate)


# Shown last and in red, because between the other output it is easy to miss. The color is left out when
# the output goes to a file, where it would only show as strange characters.
def report_errors(errors: list[str]) -> None:
    red, normal = ("\033[31m", "\033[0m") if sys.stdout.isatty() else ("", "")
    for error in errors:
        print(f"{red}Error: {error}{normal}")


# All paths are relative to the project, which is the working folder of the container.
def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--model", required=True)
    parser.add_argument("lines_files", type=Path, nargs="+")
    arguments = parser.parse_args()

    sounds: list[Sound] = []
    protected_files: list[Path] = []
    skipped_files: list[Path] = []
    errors: list[str] = []
    for lines_file in arguments.lines_files:
        new_sounds, new_protected_files, new_skipped_files, new_errors = read_sounds(lines_file, arguments.base)
        sounds += new_sounds
        protected_files += new_protected_files
        skipped_files += new_skipped_files
        errors += new_errors
    changed_sounds = [sound for sound in sounds if not is_up_to_date(sound)]
    report_unused_files(arguments.lines_files, [sound.output_file for sound in sounds] + protected_files + skipped_files)
    print(f"{len(sounds) + len(protected_files) + len(skipped_files)} sound(s) found, {len(changed_sounds)} to create, {len(protected_files)} protected by seed {PROTECTED_SEED}, {len(skipped_files)} with an unknown emotion.")
    if changed_sounds:
        synthesize(changed_sounds, arguments.model)
    if errors:
        report_errors(errors)
        sys.exit(EXIT_CODE_UNKNOWN_EMOTION)


if __name__ == "__main__":
    main()
