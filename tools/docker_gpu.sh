#!/bin/bash

# docker_gpu.sh - Gives a docker container the NVIDIA GPU. Is included by the tools that run a model in docker.
# spec: docs/ai/systems/tooling.md

# Adds the GPU to the array docker_arguments of the calling script, by passing the devices and driver
# libraries directly. The usual '--gpus all' needs the NVIDIA container toolkit to be installed and
# configured on the machine. Without a complete driver nothing is added, and the tools use the CPU.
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
