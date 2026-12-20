#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIRECTORY="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIRECTORY"

EXPORT_DIR="${EXPORT_DIR:-./generated_tiles}"
if [[ "$EXPORT_DIR" != /* ]]; then
    EXPORT_DIR="$SCRIPT_DIRECTORY/$EXPORT_DIR"
fi

mkdir -p "$EXPORT_DIR"
EXPORT_DIRECTORY="$(realpath -- "$EXPORT_DIR")"

docker build -t blender-wall-exporter "$SCRIPT_DIRECTORY"

docker run --rm \
    --user "$(id -u):$(id -g)" \
    --mount "type=bind,source=$SCRIPT_DIRECTORY,target=/workspace,readonly" \
    --mount "type=bind,source=$EXPORT_DIRECTORY,target=/exports" \
    -e HOME=/tmp \
    -e SOURCE_DIR=/workspace \
    -e EXPORT_DIR=/exports \
    blender-wall-exporter \
    -b \
    --python-exit-code 1 \
    --python /workspace/tile_variants_export_script.py

echo "Export completed. Files are in $EXPORT_DIRECTORY/"
