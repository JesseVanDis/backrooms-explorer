"""Writes an .srt file for every given voice file, with the word timings of Whisper.

Runs in the python venv that is made by tools/auto_subtitle.sh.
spec: docs/ai/systems/tooling.md
"""

import argparse
import configparser
import re
import sys
from pathlib import Path
from typing import NamedTuple

import whisper

# A silence of this many seconds starts a new cue, even in the middle of a sentence.
PAUSE_BETWEEN_CUES = 0.7
# Longer cues would not fit on one line of the screen.
MAXIMUM_CUE_LENGTH = 70


class Word(NamedTuple):
    start: float
    end: float
    text: str


# The text-to-speech tool saves the exact text next to its sounds, which is better than what Whisper
# hears. The file is optional, because recordings from elsewhere do not have it.
def read_known_text(voice_file: Path) -> str | None:
    config_file = voice_file.with_name(f"{voice_file.name}.gen.conf")
    if not config_file.exists():
        return None
    config = configparser.ConfigParser(interpolation=None)
    try:
        config.read_string(config_file.read_text(encoding="utf-8"))
    except (configparser.Error, UnicodeDecodeError) as error:
        print(f"Warning: could not read {config_file}, using what Whisper hears: {error}", file=sys.stderr)
        return None
    return config.get("generated", "text", fallback="").strip() or None


# Gives the words of the known text the timing of what Whisper heard at the same position. Whisper can
# hear more or fewer words than there are, so the position is relative.
def apply_known_text(known_text: str, heard: list[Word], duration: float) -> list[Word]:
    known = known_text.split()
    if not heard:
        heard = [Word(0.0, duration, "")]
    words: list[Word] = []
    for index, text in enumerate(known):
        first = heard[index * len(heard) // len(known)]
        last = heard[max(index * len(heard) // len(known), (index + 1) * len(heard) // len(known) - 1)]
        words.append(Word(first.start, last.end, text))
    return words


# Splits after a sentence, at a silence, and when the text gets too long to read.
def make_cues(words: list[Word]) -> list[Word]:
    cues: list[Word] = []
    for word in words:
        previous = cues[-1] if cues else None
        if (
            previous is None
            or re.search(r"[.!?\u2026][\"')]*$", previous.text)
            or word.start - previous.end > PAUSE_BETWEEN_CUES
            or len(previous.text) + 1 + len(word.text) > MAXIMUM_CUE_LENGTH
        ):
            cues.append(word)
        else:
            cues[-1] = Word(previous.start, max(previous.end, word.end), f"{previous.text} {word.text}")
    return cues


def to_timestamp(seconds: float) -> str:
    milliseconds = round(seconds * 1000)
    return f"{milliseconds // 3600000:02d}:{milliseconds // 60000 % 60:02d}:{milliseconds // 1000 % 60:02d},{milliseconds % 1000:03d}"


# PlayerSubtitles silently skips cues that do not have exactly this format.
def format_subtitle(cues: list[Word]) -> str:
    return "\n".join(
        f"{index}\n{to_timestamp(cue.start)} --> {to_timestamp(cue.end)}\n{cue.text}\n"
        for index, cue in enumerate(cues, start=1)
    )


# Whisper sees each word with the space before it, and gives words without a duration when unsure.
def listen(model: whisper.Whisper, voice_file: Path) -> tuple[list[Word], float]:
    audio = whisper.load_audio(str(voice_file))
    result = model.transcribe(audio, language="en", word_timestamps=True, fp16=False)
    words = [
        Word(float(word["start"]), float(word["end"]), word["word"].strip())
        for segment in result["segments"]
        for word in segment["words"]
        if word["word"].strip()
    ]
    return words, len(audio) / whisper.audio.SAMPLE_RATE


# Returns an exit code, so the caller knows when a file did not get a subtitle.
def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True)
    parser.add_argument("--model-folder", required=True)
    parser.add_argument("--suffix", required=True)
    parser.add_argument("voice_files", type=Path, nargs="+")
    arguments = parser.parse_args()

    model = whisper.load_model(arguments.model, device="cpu", download_root=arguments.model_folder)
    written = 0
    for voice_file in arguments.voice_files:
        words, duration = listen(model, voice_file)
        known_text = read_known_text(voice_file)
        if known_text:
            words = apply_known_text(known_text, words, duration)
        # Cues without a duration would never be visible.
        cues = [cue for cue in make_cues(words) if cue.end > cue.start]
        if not cues:
            print(f"Warning: no speech found in {voice_file}, no subtitle created.", file=sys.stderr)
            continue
        subtitle_file = voice_file.with_name(f"{voice_file.stem}{arguments.suffix}")
        subtitle = format_subtitle(cues)
        try:
            # Mode x never overwrites a subtitle that was made by hand in the meantime.
            with subtitle_file.open("x", encoding="utf-8", newline="\n") as file:
                file.write(subtitle)
        except OSError as error:
            print(f"Error: could not write {subtitle_file}: {error}", file=sys.stderr)
            continue
        written += 1
        print(f"Created {subtitle_file} ({'text from the .gen.conf' if known_text else 'text heard by Whisper'})")
        print("".join(f"    {line}\n" for line in subtitle.splitlines()), flush=True)

    print(f"Created {written} of {len(arguments.voice_files)} subtitle(s). Please check them, both the text and the timing can be wrong.")
    return 0 if written == len(arguments.voice_files) else 1


if __name__ == "__main__":
    sys.exit(main())
