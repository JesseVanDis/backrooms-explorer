#!/bin/bash

# text-to-speech.sh - Speaks the lines of every lines.md with Qwen3-TTS, in a cloned voice per actor.
# Everything is installed and run in docker, see tools/text-to-speech/.
# spec: docs/ai/systems/tooling.md

set -uo pipefail

readonly MODEL="${TTS_MODEL:-Qwen/Qwen3-TTS-12Hz-1.7B-Base}"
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
    echo "to it for every row below its '## Lines' header:"
    echo ""
    echo "  ### holes_convo1"
    echo "  | Actor | Text                | Filename | Seed |"
    echo "  |-------|---------------------|----------|------|"
    echo "  | MC    | More of those holes |          | 2    |"
    echo ""
    echo "This creates voice_holes_convo1_mc_more_of_those.flac: the file_prefix setting, the ### title, the"
    echo "actor, and the Filename or else the first 3 words. The ### title, Filename and Seed are optional."
    echo ""
    echo "The settings and actors come from $BASE_FILE. The 'Settings' and 'Actors' in"
    echo "a lines.md override those, for that file only."
    echo ""
    echo "The text and seed are saved in a <name>.flac.gen.conf next to each sound. The sound is only created"
    echo "again when one of those changes. After changing another setting, delete the sound to create it again."
    echo ""
    echo "Environment:"
    echo "  TTS_MODEL     Qwen3-TTS Base model (default: Qwen/Qwen3-TTS-12Hz-1.7B-Base)."
    echo "                Qwen/Qwen3-TTS-12Hz-0.6B-Base needs less memory."
}

# Keeps every fatal error in one format, on stderr.
fail() {
    echo "Error: $1" >&2
    exit 1
}

# Gives the container the GPU by passing the devices and driver libraries directly. The usual
# '--gpus all' needs the NVIDIA container toolkit to be installed and configured on the machine.
# Without a complete driver nothing is added, and synthesize.py falls back to the CPU.
add_gpu_arguments() {
    local device library library_path
    local -a gpu_arguments=()
    for device in /dev/nvidiactl /dev/nvidia-uvm /dev/nvidia0; do
        [ -c "$device" ] || return
        gpu_arguments+=(--device "$device" --group-add "$(stat -c %g "$device")")
    done
    for library in libcuda.so.1 libnvidia-ml.so.1 libnvidia-ptxjitcompiler.so.1; do
        library_path=$(PATH="$PATH:/sbin:/usr/sbin" ldconfig -p | awk -v name="$library" '$1 == name && /x86-64/ && !found {print $NF; found = 1}')
        [ -n "$library_path" ] || return
        gpu_arguments+=(--mount "type=bind,src=$(realpath "$library_path"),dst=/usr/lib/x86_64-linux-gnu/$library,readonly")
    done
    docker_arguments+=("${gpu_arguments[@]}")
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

echo "Preparing the docker image (the first time downloads several GB) ..."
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
add_gpu_arguments

docker run "${docker_arguments[@]}" "$IMAGE" --base "$BASE_FILE" --model "$MODEL" -- "${lines_files[@]}" \
    || fail "Could not create the speech."
