#!/bin/bash

# auto_subtitle.sh - Creates the missing English subtitles for the voice_*.flac files.
# Whisper (local) transcribes the audio, Claude (Sonnet) corrects the text and splits it into cues.
# spec: docs/ai/systems/tooling.md

set -uo pipefail

readonly CLAUDE_MODEL="sonnet"
readonly WHISPER_MODEL="${WHISPER_MODEL:-turbo}"
readonly SUBTITLE_SUFFIX="_sub_en.srt"
# The user id keeps this folder from clashing with the one of another user on the same machine.
readonly WHISPER_FOLDER="/tmp/backrooms_auto_subtitle_$(id -u)"
readonly VENV_FOLDER="$WHISPER_FOLDER/venv"
readonly VENV_READY_FILE="$VENV_FOLDER/.install_finished"

readonly SYSTEM_PROMPT='You write English subtitles for the voice lines of a first person Backrooms game.

You receive existing subtitles as style examples, the narration scripts of the scenes, and a JSON list of voice files. Each voice file has an id, its path, its duration in seconds, and the raw Whisper transcript with a [start, end, word] entry per word.

Return the subtitle cues of every voice file, using its exact id.
- Subtitle what is actually spoken. The transcript is the main source, but Whisper often mishears very short clips, screams and stretched words. Use the file name and the narration script to correct those. The script is a draft: the recording may differ from it, so do not add script lines that are not in the transcript.
- Remove obvious Whisper hallucinations (such as "Thank you for watching").
- "mc" in a file name is the main character, "stanger" is the stranger in the hole. Never write speaker names in the text.
- Match the style of the examples: natural punctuation, capitals and repeated letters for screams, one short sentence per cue.
- Start and end are in seconds, taken from the word timings. Cues are in order, do not overlap, and stay within the duration of the file.
- If a file contains no speech at all, return an empty list of cues for it.'

readonly OUTPUT_SCHEMA='{
  "type": "object",
  "required": ["files"],
  "properties": {"files": {"type": "array", "items": {
    "type": "object",
    "required": ["id", "cues"],
    "properties": {
      "id": {"type": "integer"},
      "cues": {"type": "array", "items": {
        "type": "object",
        "required": ["start", "end", "text"],
        "properties": {
          "start": {"type": "number"},
          "end": {"type": "number"},
          "text": {"type": "string"}
        }
      }}
    }
  }}}
}'

# Explains the usage, because the optional folder and the model override are not visible otherwise.
show_help() {
    echo "Usage: auto_subtitle.sh [FOLDER]"
    echo ""
    echo "Creates a <name>$SUBTITLE_SUFFIX next to every voice_*.flac that does not have one yet."
    echo "Searches the whole project, or only FOLDER when it is given."
    echo ""
    echo "Environment:"
    echo "  WHISPER_MODEL    Whisper model to use (default: turbo)"
}

# Keeps every fatal error in one format, on stderr.
fail() {
    echo "Error: $1" >&2
    exit 1
}

# Checks everything up front, so a missing program is not discovered halfway a paid run.
check_dependencies() {
    local program
    for program in claude ffmpeg ffprobe jq python3; do
        command -v "$program" >/dev/null 2>&1 || fail "$program is not found on the machine. Please install it to continue."
    done
}

# Files that already have a subtitle are left out, so manual work is never redone or overwritten.
find_files_without_subtitle() {
    local flac_file
    find "$1" -type f -name "voice_*.flac" -print0 | sort -z | while IFS= read -r -d '' flac_file; do
        [ -e "${flac_file%.flac}$SUBTITLE_SUFFIX" ] || printf '%s\0' "$flac_file"
    done
}

# Shows the cost warning and the file list. Only a bare enter continues, since the run costs tokens.
ask_confirmation() {
    local answer
    echo "WARNING: this script uses Claude ($CLAUDE_MODEL) to write the subtitles. This may cost tokens!"
    echo "The transcripts, existing subtitles and SCRIPT.md files are sent to Claude. The audio stays on this machine."
    if [ ! -f "$VENV_READY_FILE" ]; then
        echo "Whisper will first be installed in a temporary python venv: $WHISPER_FOLDER"
        echo "This downloads a few GB."
    fi
    echo ""
    echo "The following ${#flac_files[@]} file(s) will be subtitled:"
    printf '  %s\n' "${flac_files[@]}"
    echo ""
    read -r -p "Press enter to continue, or Ctrl+C to cancel: " answer || { echo ""; echo "Cancelled."; exit 1; }
    [ -z "$answer" ] || { echo "Cancelled."; exit 1; }
}

# Whisper lives in a venv in /tmp, so nothing is installed on the system itself.
# The CPU build of torch is used because /tmp is often held in RAM, and the CUDA build is many times larger.
prepare_whisper() {
    mkdir -p -m 700 "$WHISPER_FOLDER" || fail "Could not create $WHISPER_FOLDER."
    # Another user could have created this predictable path first, and would then control what is executed.
    [ -O "$WHISPER_FOLDER" ] && [ ! -L "$WHISPER_FOLDER" ] || fail "$WHISPER_FOLDER is not owned by you."

    [ -f "$VENV_READY_FILE" ] && return

    echo "Installing Whisper in $VENV_FOLDER ..."
    python3 -m venv --clear "$VENV_FOLDER" || fail "Could not create the python venv."
    "$VENV_FOLDER/bin/pip" install --quiet --disable-pip-version-check torch --index-url https://download.pytorch.org/whl/cpu \
        || fail "Could not install torch."
    "$VENV_FOLDER/bin/pip" install --quiet --disable-pip-version-check openai-whisper \
        || fail "Could not install Whisper."
    # Written last, so an interrupted installation is redone on the next run.
    touch "$VENV_READY_FILE"
}

# Transcribes all files in one go, so the model is loaded only once.
# The links are named after the index, because different scenes can have voice files with the same name.
transcribe_files() {
    local index
    local -a links=()
    for index in "${!flac_files[@]}"; do
        ln -s "$(realpath "${flac_files[$index]}")" "$work_folder/$index.flac"
        links+=("$work_folder/$index.flac")
    done

    echo "Transcribing with Whisper ($WHISPER_MODEL) ..."
    "$VENV_FOLDER/bin/whisper" "${links[@]}" \
        --model "$WHISPER_MODEL" --model_dir "$WHISPER_FOLDER/models" \
        --device cpu --fp16 False \
        --language en --word_timestamps True \
        --output_format json --output_dir "$work_folder" --verbose False \
        || fail "Whisper failed."
}

# Combines the Whisper results into one compact list, to keep the amount of input tokens low.
collect_transcripts() {
    local index duration
    for index in "${!flac_files[@]}"; do
        if [ ! -f "$work_folder/$index.json" ]; then
            echo "Warning: Whisper could not transcribe ${flac_files[$index]}" >&2
            continue
        fi
        duration=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "${flac_files[$index]}") \
            || fail "Could not read the duration of ${flac_files[$index]}."
        jq -c --argjson id "$index" --arg path "${flac_files[$index]}" --argjson duration "$duration" \
            '{id: $id, path: $path, duration: $duration, text: .text,
              words: [.segments[].words[]? | [.start, .end, .word]]}' \
            "$work_folder/$index.json" || fail "Could not read the transcript of ${flac_files[$index]}."
    done | jq -s -c '.' > "$work_folder/transcripts.json"
}

# Adds the existing subtitles and narration scripts, since those show the wanted style and the intended words.
build_prompt() {
    local voice_folder file
    echo "# Existing subtitles (style examples)"
    find . -type f -name "voice_*$SUBTITLE_SUFFIX" -print0 | sort -z | while IFS= read -r -d '' file; do
        printf '\n## %s\n' "$file"
        cat "$file"
    done
    printf '\n\n# Narration scripts\n'
    printf '%s\0' "${flac_files[@]}" | xargs -0 dirname -z | sort -zu | while IFS= read -r -d '' voice_folder; do
        file="$voice_folder/../docs/SCRIPT.md"
        [ -f "$file" ] || continue
        printf '\n## Script for %s\n' "$voice_folder"
        cat "$file"
    done
    printf '\n\n# Voice files to subtitle\n'
    cat "$work_folder/transcripts.json"
}

# One request for all files, so the examples and scripts are only paid for once.
# Claude gets no tools and no project settings: it only has to return text, and this saves tokens.
ask_claude() {
    local claude_status=0
    echo "Writing subtitles with Claude ($CLAUDE_MODEL) ..."
    build_prompt > "$work_folder/prompt.txt"
    (
        cd "$work_folder" || exit 1
        claude --print --model "$CLAUDE_MODEL" --safe-mode --tools "" --no-session-persistence \
            --system-prompt "$SYSTEM_PROMPT" --json-schema "$OUTPUT_SCHEMA" --output-format json \
            < prompt.txt > response.json
    ) || claude_status=$?

    if [ "$claude_status" -ne 0 ] || ! jq -e '.is_error == false and (.structured_output.files | type == "array")' "$work_folder/response.json" >/dev/null 2>&1; then
        jq -r '.result // empty' "$work_folder/response.json" >&2 2>/dev/null
        # A failed request can still have cost tokens.
        report_tokens
        fail "Claude did not return usable subtitles (exit code $claude_status)."
    fi
}

# The .srt is formatted here instead of by Claude, because PlayerSubtitles silently skips malformed cues.
# The parameter of pad is not called $length, because jq would then replace the length function inside it.
# Line breaks are removed from the text since a line with only a number would be read as a new cue.
format_subtitle() {
    jq -r --argjson id "$1" --slurpfile transcripts "$work_folder/transcripts.json" '
        def pad($width): tostring | (("0" * ($width - length)) // "") + .;
        def timestamp:
            (. * 1000 | round) as $ms
            | "\($ms / 3600000 | floor | pad(2)):\($ms / 60000 | floor % 60 | pad(2)):\($ms / 1000 | floor % 60 | pad(2)),\($ms % 1000 | pad(3))";
        ($transcripts[0][] | select(.id == $id) | .duration) as $duration
        | [.structured_output.files[] | select(.id == $id) | .cues[]
            | {start: ([.start, 0] | max), end: ([.end, $duration] | min), text: (.text | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; ""))}
            | select(.end > .start and .text != "")]
        | sort_by(.start)
        | to_entries
        | map("\(.key + 1)\n\(.value.start | timestamp) --> \(.value.end | timestamp)\n\(.value.text)\n")
        | join("\n")
    ' "$work_folder/response.json"
}

# Writes the subtitles and names every file that did not get one, so nothing is skipped unnoticed.
write_subtitles() {
    local index subtitle_file subtitle
    local written=0
    echo ""
    for index in "${!flac_files[@]}"; do
        subtitle_file="${flac_files[$index]%.flac}$SUBTITLE_SUFFIX"
        subtitle=$(format_subtitle "$index") || subtitle=""
        if [ -z "$subtitle" ]; then
            echo "Warning: no subtitle created for ${flac_files[$index]}" >&2
        elif [ -e "$subtitle_file" ]; then
            echo "Warning: $subtitle_file was created in the meantime, not overwriting it" >&2
        elif printf '%s\n' "$subtitle" > "$subtitle_file"; then
            written=$((written + 1))
            echo "Created $subtitle_file"
            printf '%s\n' "$subtitle" | sed 's/^/    /'
        else
            echo "Error: could not write $subtitle_file" >&2
        fi
    done
    echo ""
    echo "Created $written of ${#flac_files[@]} subtitle(s). Please check them, both the text and the timing can be wrong."
    [ "$written" -eq "${#flac_files[@]}" ]
}

# Reports the costs per model, because Claude Code can use a second model for background work.
report_tokens() {
    echo ""
    echo "Tokens used:"
    jq -r '
        (.modelUsage | to_entries[] |
            "  \(.key): \(.value.inputTokens) input, \(.value.cacheCreationInputTokens) cache write, \(.value.cacheReadInputTokens) cache read, \(.value.outputTokens) output"),
        "  Total: \([.modelUsage[] | .inputTokens + .cacheCreationInputTokens + .cacheReadInputTokens + .outputTokens] | add // 0) tokens (API price: $\(.total_cost_usd * 10000 | round / 10000))"
    ' "$work_folder/response.json" 2>/dev/null || echo "  unknown, Claude did not report any usage"
}

if [ "${1:-}" = "--help" ]; then
    show_help
    exit 0
fi

search_folder="."
if [ $# -gt 0 ]; then
    [ -d "$1" ] || fail "Folder '$1' does not exist."
    search_folder=$(realpath "$1")
fi
cd "$(dirname "$0")/.." || exit 1

check_dependencies

mapfile -d '' -t flac_files < <(find_files_without_subtitle "$search_folder")
if [ ${#flac_files[@]} -eq 0 ]; then
    echo "Every voice_*.flac already has a subtitle, nothing to do."
    exit 0
fi

ask_confirmation

work_folder=$(mktemp -d) || fail "Could not create a temporary folder."
trap 'rm -rf "$work_folder"' EXIT

prepare_whisper
transcribe_files
collect_transcripts || fail "Could not collect the transcripts."
[ "$(jq length "$work_folder/transcripts.json")" -gt 0 ] || fail "Whisper did not transcribe any file."
ask_claude
write_status=0
write_subtitles || write_status=1
report_tokens
echo ""
echo "Whisper is kept in $WHISPER_FOLDER for the next run. Remove that folder to free the space."
exit "$write_status"
