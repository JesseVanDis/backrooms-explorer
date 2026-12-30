#!/bin/bash

# auto_subtitle.sh - Creates the missing English subtitles for the voice_*.flac files.
# Whisper transcribes the audio in docker, on the GPU when possible, see tools/auto_subtitle/.
# spec: docs/ai/systems/tooling.md

set -uo pipefail

readonly WHISPER_MODEL="${WHISPER_MODEL:-turbo}"
readonly SUBTITLE_SUFFIX="_sub_en.srt"
readonly DOCKER_FOLDER="tools/auto_subtitle"
readonly IMAGE="backrooms-auto-subtitle"
readonly MODEL_VOLUME="backrooms-auto-subtitle-models"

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

# Files that already have a subtitle are left out, so manual work is never redone or overwritten.
find_files_without_subtitle() {
    local flac_file
    find "$1" -type f -name "voice_*.flac" -print0 | sort -z | while IFS= read -r -d '' flac_file; do
        [ -e "${flac_file%.flac}$SUBTITLE_SUFFIX" ] || printf '%s\0' "$flac_file"
    done
}

if [ "${1:-}" = "--help" ]; then
    show_help
    exit 0
fi

search_folder=$(realpath "${1:-$(dirname "$0")/..}")
[ -d "$search_folder" ] || fail "Folder '$1' does not exist."
cd "$(dirname "$0")/.." || exit 1

mapfile -d '' -t flac_files < <(find_files_without_subtitle "$search_folder")
if [ ${#flac_files[@]} -eq 0 ]; then
    echo "Every voice_*.flac already has a subtitle, nothing to do."
    exit 0
fi
# Relative to the search folder, which is the working folder of the container.
flac_files=("${flac_files[@]#"$search_folder/"}")
echo "The following ${#flac_files[@]} file(s) will be subtitled:"
printf '  %s\n' "${flac_files[@]}"
echo ""

command -v docker >/dev/null 2>&1 || fail "docker is not found on the machine. Please install it to continue."
docker info >/dev/null 2>&1 || fail "docker is not running, or you are not allowed to use it."

echo "Preparing the docker image (the first time downloads several GB) ..."
docker build --tag "$IMAGE" "$DOCKER_FOLDER" || fail "Could not build the docker image."

docker_arguments=(
    --rm --init
    --user "$(id -u):$(id -g)"
    --workdir "/search$search_folder"
    --mount "type=volume,src=$MODEL_VOLUME,dst=/models"
)
# The container only gets the folders that need a subtitle, not the rest of the project.
mapfile -d '' -t voice_folders < <(printf '%s\0' "${flac_files[@]}" | xargs -0 dirname -z -- | sort -zu)
for voice_folder in "${voice_folders[@]}"; do
    voice_folder=$(realpath "$search_folder/$voice_folder")
    docker_arguments+=(--mount "type=bind,src=$voice_folder,dst=/search$voice_folder")
done
# A terminal makes the download progress readable and lets Ctrl+C stop the container.
[ -t 0 ] && [ -t 1 ] && docker_arguments+=(--interactive --tty)
# shellcheck source=tools/docker_gpu.sh
source tools/docker_gpu.sh || fail "Could not read tools/docker_gpu.sh."
add_gpu_arguments

docker run "${docker_arguments[@]}" "$IMAGE" --model "$WHISPER_MODEL" --suffix "$SUBTITLE_SUFFIX" -- "${flac_files[@]}" \
    || fail "Not every subtitle was created."
