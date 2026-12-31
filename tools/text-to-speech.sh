#!/bin/bash

# text-to-speech.sh - Speaks the lines of every lines.md with Qwen3-TTS, in a cloned voice per actor.
# Everything is installed and run in docker, see tools/text-to-speech/.
# spec: docs/ai/systems/tooling.md

set -uo pipefail

readonly MODEL="${TTS_MODEL:-Qwen/Qwen3-TTS-12Hz-1.7B-Base}"
# The same number as in synthesize.py.
readonly EXIT_CODE_UNKNOWN_EMOTION=3
readonly IMAGE="backrooms-text-to-speech"
readonly MODEL_VOLUME="backrooms-text-to-speech-models"
PROJECT_FOLDER="$(realpath "$(dirname "$0")/..")"
readonly PROJECT_FOLDER
readonly DOCKER_FOLDER="$PROJECT_FOLDER/tools/text-to-speech"
readonly BASE_FILE="tools/text-to-speech/base.md"

# Explains when a file is created again, because unchanged lines are skipped.
show_help() {
    echo "Usage: text-to-speech.sh [FOLDER]"
    echo ""
    echo "Searches the whole project, or only FOLDER, for files named lines.md. Creates a .flac file next"
    echo "to it for the rows below its '## Lines' header:"
    echo ""
    echo "  ### holes_convo1"
    echo "  | Actor | Text                | Filename | Seed |"
    echo "  |-------|---------------------|----------|------|"
    echo "  | MC    | More of those holes |          | 2    |"
    echo ""
    echo "This creates voice_holes_convo1_more_of_those.flac: the file_prefix setting, the ### title, and the"
    echo "Filename or else the first 3 words. The ### title, Filename and Seed are optional."
    echo ""
    echo "Rows with the same Filename below the same ### title are joined in one sound, in the order of the"
    echo "table. The actors can be different, such as in a conversation. The line_pause setting is the silence"
    echo "between them in seconds. With a negative value the lines overlap."
    echo ""
    echo "An [emotion] in the text, such as '[Whisper] Is anybody there?', applies to the text after it. Its"
    echo "description is in the 'Emotions' table, where 'Yell, Yells' gives an emotion one or more aliases."
    echo "Lines with an unknown emotion are not created."
    echo ""
    echo "[pause 3s] or [pause 500ms] in the text adds a silence. In a row with only a pause it is used"
    echo "instead of the line_pause, and that row does not need an actor."
    echo ""
    echo "An actor can have a Speed, such as 1.15 to speak 15% faster. The pitch stays the same."
    echo ""
    echo "The settings, emotions and actors come from $BASE_FILE. The 'Settings', 'Emotions'"
    echo "and 'Actors' in a lines.md add to or override those, for that file only."
    echo ""
    echo "The actors, recordings (as md5), texts, seeds, speeds and emotions are saved in a <name>.flac.gen.conf next to each sound. The sound is only created"
    echo "again when one of those changes. After changing another setting, delete the sound to create it again."
    echo "A sound with seed -1 on any of its lines is never created or replaced, to protect a sound that was edited by hand."
    echo ""
    echo "Environment:"
    echo "  TTS_MODEL     Qwen3-TTS Base model (default: Qwen/Qwen3-TTS-12Hz-1.7B-Base)."
    echo "                Qwen/Qwen3-TTS-12Hz-0.6B-Base needs less memory, but can not be used with emotions."
}

# Keeps every fatal error in one format, on stderr.
fail() {
    echo "Error: $1" >&2
    exit 1
}

if [ "${1:-}" = "--help" ]; then
    show_help
    exit 0
fi
if [ $# -gt 1 ]; then
    show_help >&2
    exit 1
fi

search_folder="$PROJECT_FOLDER"
if [ $# -eq 1 ]; then
    [ -d "$1" ] || fail "Folder '$1' does not exist."
    search_folder=$(realpath "$1")
    # Only the project is available inside the container.
    [[ "$search_folder/" == "$PROJECT_FOLDER/"* ]] || fail "Folder '$1' is not inside the project."
fi
cd "$PROJECT_FOLDER" || exit 1
[ -f "$BASE_FILE" ] || fail "'$BASE_FILE' does not exist."

# Hidden folders are skipped, such as the cache of Godot.
mapfile -d '' -t lines_files < <(find "$search_folder" -mindepth 1 -name ".*" -prune -o -type f -name "lines.md" -printf '%p\0' | sort -z)
[ ${#lines_files[@]} -gt 0 ] || fail "No lines.md found in '$search_folder'."
lines_files=("${lines_files[@]#"$PROJECT_FOLDER/"}")
echo "Found:"
printf '  %s\n' "${lines_files[@]}"

command -v docker >/dev/null 2>&1 || fail "docker is not found on the machine. Please install it to continue."
docker info >/dev/null 2>&1 || fail "docker is not running, or you are not allowed to use it."

# The build also runs when the image exists, to include changes of the script. That only takes a moment.
if docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "Checking the docker image (already downloaded) ..."
else
    echo "Creating the docker image. This downloads several GB, but is only needed once ..."
fi
docker build --tag "$IMAGE" "$DOCKER_FOLDER" || fail "Could not build the docker image."

docker_arguments=(
    --rm --init
    --user "$(id -u):$(id -g)"
    --workdir /project
    --mount "type=bind,src=$PROJECT_FOLDER,dst=/project,readonly"
    --mount "type=volume,src=$MODEL_VOLUME,dst=/models"
)
# The project is read only, except for the folders that get the sound files.
for lines_file in "${lines_files[@]}"; do
    lines_folder=$(dirname "$lines_file")
    docker_arguments+=(--mount "type=bind,src=$PROJECT_FOLDER/$lines_folder,dst=/project/$lines_folder")
done
# A terminal makes the download progress readable and lets Ctrl+C stop the container.
[ -t 0 ] && [ -t 1 ] && docker_arguments+=(--interactive --tty)
# shellcheck source=tools/docker_gpu.sh
source tools/docker_gpu.sh || fail "Could not read tools/docker_gpu.sh."
add_gpu_arguments

docker run "${docker_arguments[@]}" "$IMAGE" --base "$BASE_FILE" --model "$MODEL" -- "${lines_files[@]}"
exit_code=$?
# Unknown emotions are already reported in red, as the last output. Another error below it would hide that.
[ "$exit_code" -eq "$EXIT_CODE_UNKNOWN_EMOTION" ] && exit 1
[ "$exit_code" -eq 0 ] || fail "Could not create the speech."
