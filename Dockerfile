FROM debian:13-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg icecast2 python3 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --no-create-home --user-group radio \
    && install -d -o radio -g radio -m 0700 /data

WORKDIR /app
COPY server/ ./
USER radio
ENTRYPOINT ["python3", "/app/start_vps.py"]
