# Everything text-to-speech.sh needs, so nothing has to be installed on the machine itself.
# spec: docs/ai/systems/tooling.md
# The digest is the exact image, because the content behind the name python:3.12-slim changes over time.
FROM python:3.12-slim@sha256:df5f432ededef71dda688441d1e57f631b2427541ac6cce5cf65da41745d3f76

# sox is called by the qwen-tts package. It has no fixed version, because Debian removes old versions
# from its servers and the build would then fail.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends sox \
    && rm -rf /var/lib/apt/lists/*

# torch and torchaudio have to be the same version, and come from the index with the CUDA builds.
RUN pip install --no-cache-dir torch==2.10.0 torchaudio==2.10.0 --index-url https://download.pytorch.org/whl/cu128
# Contains the packages that qwen-tts needs too. --no-deps makes sure that nothing else is installed.
COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir --no-deps -r /app/requirements.txt && pip check

# The container runs as the user that started it, who has no home folder or user name in here.
# A new docker volume copies the permissions of /models, which makes it writable for that user.
RUN mkdir /models && chmod 777 /models
ENV HOME=/tmp \
    USER=text-to-speech \
    HF_HOME=/models \
    HF_HUB_DISABLE_TELEMETRY=1 \
    NUMBA_CACHE_DIR=/tmp/numba \
    PYTHONUNBUFFERED=1

COPY synthesize.py /app/synthesize.py
ENTRYPOINT ["python", "/app/synthesize.py"]
