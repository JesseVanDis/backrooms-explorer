#!/bin/bash

# auto_subtitle.sh - Creates the missing English subtitles for the voice_*.flac files.
# Whisper transcribes the audio on this machine, see tools/auto_subtitle/.
# spec: docs/ai/systems/tooling.md

set -uo pipefail

readonly WHISPER_MODEL="${WHISPER_MODEL:-turbo}"
readonly SUBTITLE_SUFFIX="_sub_en.srt"
readonly SCRIPT_FOLDER="tools/auto_subtitle"
readonly REQUIREMENTS_FILE="$SCRIPT_FOLDER/requirements.txt"
# The user id keeps this folder from clashing with the one of another user on the same machine.
WHISPER_FOLDER="/tmp/backrooms_auto_subtitle_$(id -u)"
readonly WHISPER_FOLDER
readonly VENV_FOLDER="$WHISPER_FOLDER/venv"
# A copy of the requirements that were installed, to notice when these have changed.
readonly VENV_READY_FILE="$VENV_FOLDER/.installed_requirements.txt"

# Explains the usage, because the optional folder and the model override are not visible otherwise.
show_help() {
    echo "Usage: auto_subtitle.sh [FOLDER]"
    echo ""
    echo "Creates a <name>$SUBTITLE_SUFFIX next to every voice_*.flac that does not have one yet."
    echo "Searches the whole project, or only FOLDER when it is given."
    echo ""
    echo "The text comes from the .gen.conf of text-to-speech.sh when there is one, and otherwise from Whisper."
    echo ""
    echo "Environment:"
    echo "  WHISPER_MODEL    Whisper model to use (default: turbo)"
}

# Keeps every fatal error in one format, on stderr.
fail() {
    echo "Error: $1" >&2
    exit 1
}

# Checks everything up front, so a missing program is not discovered after a long download.
check_dependencies() {
    local program
    for program in ffmpeg python3; do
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

# Whisper lives in a venv in /tmp, so nothing is installed on the system itself.
# The CPU build of torch is used because /tmp is often held in RAM, and the CUDA build is many times larger.
prepare_whisper() {
    mkdir -p -m 700 "$WHISPER_FOLDER" || fail "Could not create $WHISPER_FOLDER."
    # Another user could have created this predictable path first, and would then control what is executed.
    [ -O "$WHISPER_FOLDER" ] && [ ! -L "$WHISPER_FOLDER" ] || fail "$WHISPER_FOLDER is not owned by you."

    cmp -s "$REQUIREMENTS_FILE" "$VENV_READY_FILE" && return

    echo "Installing Whisper in $VENV_FOLDER (this downloads a few GB) ..."
    python3 -m venv --clear "$VENV_FOLDER" || fail "Could not create the python venv."
    # --no-deps makes sure that only the fixed versions are installed.
    "$VENV_FOLDER/bin/pip" install --quiet --disable-pip-version-check --no-deps -r "$REQUIREMENTS_FILE" \
        || fail "Could not install Whisper. The fixed versions are made for python 3.13, this is $(python3 -V)."
    # Written last, so an interrupted installation is redone on the next run.
    cp "$REQUIREMENTS_FILE" "$VENV_READY_FILE"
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
echo "The following ${#flac_files[@]} file(s) will be subtitled:"
printf '  %s\n' "${flac_files[@]}"
echo ""

prepare_whisper
echo "Transcribing with Whisper ($WHISPER_MODEL) ..."
write_status=0
"$VENV_FOLDER/bin/python" "$SCRIPT_FOLDER/write_subtitles.py" --model "$WHISPER_MODEL" \
    --model-folder "$WHISPER_FOLDER/models" --suffix "$SUBTITLE_SUFFIX" -- "${flac_files[@]}" || write_status=1
echo ""
echo "Whisper is kept in $WHISPER_FOLDER for the next run. Remove that folder to free the space."
exit "$write_status"
