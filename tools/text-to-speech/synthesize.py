"""Turns the lines of every lines.md into .flac files with Qwen3-TTS.

Runs inside the docker container that is started by tools/text-to-speech.sh.
spec: docs/ai/systems/tooling.md
"""

import argparse
import configparser
import contextlib
import io
import re
import sys
from datetime import datetime
from pathlib import Path
from typing import NamedTuple, NoReturn

KNOWN_SETTINGS = {"language", "default_temperature", "default_top_p", "default_seed", "file_prefix"}

# The exact version of each model, because a new upload would change how all voices sound.
MODEL_REVISIONS = {
    "Qwen/Qwen3-TTS-12Hz-1.7B-Base": "fd4b254389122332181a7c3db7f27e918eec64e3",
    "Qwen/Qwen3-TTS-12Hz-0.6B-Base": "5d83992436eae1d760afd27aff78a71d676296fc",
}

# This seed marks a sound that was edited by hand, which must never be replaced.
PROTECTED_SEED = -1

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


class Job(NamedTuple):
    output_file: Path
    actor: str
    text: str
    seed: int
    voice: Voice
    language: str
    temperature: float
    top_p: float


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


# Markdown markup would otherwise be read out loud. Tags such as [yells] are an ElevenLabs feature
# that a cloned Qwen voice does not understand, so these are removed as well.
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
# and its text always come from the same row, because the text has to match what is said in it.
def read_actors(markdown_file: Path) -> dict[str, Voice]:
    return {
        actor_key(row.cells["actor"]): Voice(row.cells["referenceaudio"].strip("`"), row.cells["referencetext"])
        for row in read_section(markdown_file, "Actors", ["Actor", "ReferenceAudio", "Reference_Text"])
        if row.cells["referenceaudio"]
    }


# Names the place of a wrong number, since it can come from several files.
def to_number(value: str, number_type: type, description: str) -> int | float:
    try:
        return number_type(value)
    except ValueError:
        fail(f"{description} should be a number, but is '{value}'.")


# Makes a part of a file name safe, and joins the parts the same with or without a '_' at the end.
def name_part(text: str) -> str:
    return re.sub(r"[\W_]+", "_", text.lower().replace("'", "").replace("\u2019", "")).strip("_")


# Follows the names of the other recordings, such as voice_holes_convo1_mc_hello1.
def base_name_of(row: Row, file_prefix: str) -> str:
    text = clean_text(row.cells["text"])
    file_name = clean_text(row.cells.get("filename", ""))
    description = name_part(file_name.removesuffix(".flac")) or "_".join(name_part(text).split("_")[:WORDS_IN_NAME])
    parts = [name_part(file_prefix), name_part(row.subtitle), name_part(clean_text(row.cells["actor"])), description]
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


# Compares with the .conf file, because the name of the sound file does not show the seed or the exact
# text. A missing or damaged .conf file counts as changed, as it is then unknown what was made.
def is_up_to_date(job: Job) -> bool:
    config_file = generated_config_file(job.output_file)
    if not job.output_file.exists() or not config_file.exists():
        return False
    config = configparser.ConfigParser(interpolation=None)
    try:
        config.read_string(config_file.read_text(encoding="utf-8"))
    except (configparser.Error, UnicodeDecodeError):
        return False
    return (
        config.get("generated", "text", fallback=None) == job.text
        and config.get("generated", "seed", fallback=None) == str(job.seed)
    )


# Only text and seed are compared later. The rest is there to be able to make the same sound again.
def write_generated_config(job: Job, model_name: str, duration: float) -> None:
    config = configparser.ConfigParser(interpolation=None)
    config["generated"] = {
        "actor": job.actor,
        "text": job.text,
        "seed": str(job.seed),
        "language": job.language,
        "temperature": str(job.temperature),
        "top_p": str(job.top_p),
        "reference_audio": job.voice.reference_audio,
        "reference_text": job.voice.reference_text,
        "model": model_name,
        "duration_seconds": f"{duration:.2f}",
        "generated_at": datetime.now().astimezone().isoformat(timespec="seconds"),
    }
    with generated_config_file(job.output_file).open("w", encoding="utf-8") as file:
        file.write("# Written by tools/text-to-speech.sh. The sound is made again when the text or seed in lines.md changes.\n")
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
# of the protected lines, which do not get a job and are therefore never written.
def read_jobs(lines_file: Path, base_file: Path) -> tuple[list[Job], list[Path]]:
    settings = read_settings(base_file) | read_settings(lines_file)
    actors = read_actors(base_file) | read_actors(lines_file)
    temperature = to_number(settings.get("default_temperature", "0.9"), float, f"default_temperature of {lines_file}")
    top_p = to_number(settings.get("default_top_p", "1.0"), float, f"default_top_p of {lines_file}")

    file_prefix = settings.get("file_prefix", "")

    rows: list[tuple[Row, int]] = []
    for row in read_section(lines_file, "Lines", ["Actor", "Text"]):
        seed = row.cells.get("seed") or settings.get("default_seed", "1")
        rows.append((row, int(to_number(seed, int, f"{lines_file}:{row.line_number}: the seed"))))

    # Collected before the other lines get a name, so none of those can get the name of a protected file.
    protected_names = {base_name_of(row, file_prefix) for row, seed in rows if seed == PROTECTED_SEED}
    protected_files = [lines_file.parent / f"{name}.flac" for name in sorted(protected_names)]
    for file in protected_files:
        if not file.exists():
            print(f"Warning: {file} does not exist, and is not created because its seed is {PROTECTED_SEED}.")

    jobs: list[Job] = []
    used_names: set[str] = set(protected_names)
    seen: set[tuple[str, str, str, str, int]] = set()
    for row, seed in rows:
        if seed == PROTECTED_SEED:
            continue
        place = f"{lines_file}:{row.line_number}"
        actor = clean_text(row.cells["actor"])
        text = clean_text(row.cells["text"])
        if "[" in row.cells["text"]:
            print(f"Note: {place}: [tags] are not supported and are left out.")
        if not text:
            print(f"Warning: {place}: no text to speak, skipping it.")
            continue
        if actor_key(actor) not in actors:
            fail(f"{place}: actor '{actor}' has no ReferenceAudio in the Actors of {base_file.name} or {lines_file.name}.")
        voice = actors[actor_key(actor)]
        if not Path(voice.reference_audio).is_file():
            fail(f"{place}: the ReferenceAudio of '{actor}' does not exist in the project: {voice.reference_audio}")
        # A line that is in the same table twice only has to be made once.
        file_name = clean_text(row.cells.get("filename", ""))
        line_key = (row.subtitle, file_name, actor_key(actor), text, seed)
        if line_key in seen:
            continue
        seen.add(line_key)
        base_name = base_name_of(row, file_prefix)
        # Numbering these would be a guess about which of the two files was edited.
        if base_name in protected_names:
            fail(f"{place}: gets the same name as a line with seed {PROTECTED_SEED}: {base_name}.flac. Give one of them another Filename.")
        jobs.append(Job(
            output_file=lines_file.parent / output_name(base_name, used_names),
            actor=actor,
            text=text,
            seed=seed,
            voice=voice,
            language=settings.get("language", "Auto"),
            temperature=temperature,
            top_p=top_p,
        ))
    if not rows:
        print(f"Warning: {lines_file} has no lines below a '## Lines' header.")
    return jobs, protected_files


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


# The heavy imports are in here, so mistakes in the .md files are reported immediately.
def synthesize(jobs: list[Job], model_name: str) -> None:
    import soundfile
    import torch
    from huggingface_hub import snapshot_download

    qwen_model = import_qwen_model()

    has_gpu = torch.cuda.is_available()
    if not has_gpu:
        print("Warning: no usable NVIDIA GPU, running on the CPU. This is a lot slower.")
    print(f"Loading {model_name} (downloaded on the first run) ...")
    if model_name not in MODEL_REVISIONS:
        print(f"Warning: {model_name} has no fixed version in synthesize.py, using the latest one.")
    # Downloaded separately, so the fixed version applies to every part of the model. An exact version
    # that was downloaded before is used without internet.
    model_folder = snapshot_download(model_name, revision=MODEL_REVISIONS.get(model_name))
    model = qwen_model.from_pretrained(
        model_folder,
        device_map="cuda:0" if has_gpu else "cpu",
        dtype=torch.bfloat16 if has_gpu else torch.float32,
        attn_implementation="sdpa",
    )

    # Made once per voice, since it is the same for all of its lines.
    prompts = {
        voice: model.create_voice_clone_prompt(
            ref_audio=voice.reference_audio,
            ref_text=voice.reference_text or None,
            x_vector_only_mode=not voice.reference_text,
        )
        for voice in {job.voice for job in jobs}
    }

    for index, job in enumerate(jobs, start=1):
        print(f"[{index}/{len(jobs)}] {job.actor}: {job.text}")
        # Set per line, so a line does not depend on the lines before it.
        torch.manual_seed(job.seed)
        token_limit = maximum_tokens(job.text)
        waves, sample_rate = model.generate_voice_clone(
            text=job.text,
            language=job.language,
            voice_clone_prompt=prompts[job.voice],
            max_new_tokens=token_limit,
            temperature=job.temperature,
            top_p=job.top_p,
        )
        # Renamed when complete, because a half written file would count as finished on the next run.
        partial_file = job.output_file.with_suffix(".partial")
        soundfile.write(partial_file, waves[0], sample_rate, format="FLAC")
        duration = len(waves[0]) / sample_rate
        # The old .conf file goes first, so it can never describe a sound that it does not belong to.
        generated_config_file(job.output_file).unlink(missing_ok=True)
        partial_file.rename(job.output_file)
        write_generated_config(job, model_name, duration)
        print(f"    {job.output_file} ({duration:.1f}s)")
        if duration >= (token_limit - 2) / TOKENS_PER_SECOND:
            print("    Warning: this line did not end by itself and is cut off. Try another seed.")


# All paths are relative to the project, which is the working folder of the container.
def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--model", required=True)
    parser.add_argument("lines_files", type=Path, nargs="+")
    arguments = parser.parse_args()

    jobs: list[Job] = []
    protected_files: list[Path] = []
    for lines_file in arguments.lines_files:
        new_jobs, new_protected_files = read_jobs(lines_file, arguments.base)
        jobs += new_jobs
        protected_files += new_protected_files
    changed_jobs = [job for job in jobs if not is_up_to_date(job)]
    report_unused_files(arguments.lines_files, [job.output_file for job in jobs] + protected_files)
    print(f"{len(jobs) + len(protected_files)} line(s) found, {len(changed_jobs)} to create, {len(protected_files)} protected by seed {PROTECTED_SEED}.")
    if changed_jobs:
        synthesize(changed_jobs, arguments.model)


if __name__ == "__main__":
    main()
