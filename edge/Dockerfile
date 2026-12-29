# Multi-purpose edge client image for the IoT simulator and Pub/Sub bridge.
FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Pin dependency version to match pixi.toml.
RUN pip install --no-cache-dir paho-mqtt==2.1.0

COPY simulator/ ./simulator/
COPY scripts/edge_bridge.py ./scripts/edge_bridge.py

# Run as an unprivileged user.
RUN useradd --create-home --shell /usr/sbin/nologin edgeuser
USER edgeuser

CMD ["python", "scripts/edge_bridge.py"]
