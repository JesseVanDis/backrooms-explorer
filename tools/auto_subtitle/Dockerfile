# Everything auto_subtitle.sh needs, so nothing has to be installed on the machine itself.
# spec: docs/ai/systems/tooling.md
# The digest is the exact image, because the content behind the name python:3.12-slim changes over time.
FROM python:3.12-slim@sha256:df5f432ededef71dda688441d1e57f631b2427541ac6cce5cf65da41745d3f76

# Whisper reads the audio with ffmpeg. It has no fixed version, because Debian removes old versions from
# its servers and the build would then fail.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

# Comes from the index with the CUDA builds. These also work without a GPU.
RUN pip install --no-cache-dir torch==2.10.0 --index-url https://download.pytorch.org/whl/cu128

# On the GPU, Whisper finds the word timings with code that is compiled when it starts.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*

# Whisper is built during the installation. That uses these fixed versions, because pip would otherwise
# take the latest build tools. --no-deps makes sure that nothing else is installed.
COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir setuptools==78.1.0 wheel==0.48.0 \
    && pip install --no-cache-dir --no-deps --no-build-isolation -r /app/requirements.txt \
    && pip check

# The container runs as the user that started it, who has no home folder or user name in here.
# TRITON_LIBCUDA_PATH is the folder where tools/docker_gpu.sh puts the driver libraries.
# A new docker volume copies the permissions of /models, which makes it writable for that user.
RUN mkdir /models && chmod 777 /models
ENV HOME=/tmp \
    USER=auto-subtitle \
    XDG_CACHE_HOME=/models \
    NUMBA_CACHE_DIR=/tmp/numba \
    TRITON_LIBCUDA_PATH=/usr/lib/x86_64-linux-gnu \
    PYTHONUNBUFFERED=1

COPY write_subtitles.py /app/write_subtitles.py
ENTRYPOINT ["python", "/app/write_subtitles.py"]
