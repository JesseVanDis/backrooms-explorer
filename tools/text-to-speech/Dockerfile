# Everything text-to-speech.sh needs, so nothing has to be installed on the machine itself.
# spec: docs/ai/systems/tooling.md
FROM python:3.12-slim

# sox is called by the qwen-tts package.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends sox \
    && rm -rf /var/lib/apt/lists/*

# torch and torchaudio have to be the same version, and come from the index with the CUDA builds.
RUN pip install --no-cache-dir torch==2.10.0 torchaudio==2.10.0 --index-url https://download.pytorch.org/whl/cu128
RUN pip install --no-cache-dir qwen-tts==0.1.1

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
