#!/usr/bin/env python3
"""Forward telemetry JSON messages from the local edge MQTT broker to Google Cloud Pub/Sub."""

import base64
import json
import logging
import math
import os
import subprocess
import time
import urllib.error
import urllib.request

import paho.mqtt.client as mqtt

REQUIRED_FIELDS = ("device", "ts", "temperature", "humidity", "battery")
NUMERIC_FIELDS = ("temperature", "humidity", "battery")
OPTIONAL_NUMERIC_FIELDS = ("co2", "pm25", "pressure", "rssi")


class PubSubAuthError(RuntimeError):
    """Raised when Google Cloud Pub/Sub rejects an OAuth bearer token (HTTP 401)."""


class TokenCache:
    """Cache a Google Cloud OAuth access token from gcloud for short-lived reuse."""

    def __init__(self, ttl_seconds: int = 3000) -> None:
        self._token: str | None = None
        self._expires_at: float = 0.0
        self._ttl_seconds = ttl_seconds

    def invalidate(self) -> None:
        """Clear the cached OAuth token so the next call fetches a fresh token."""
        self._token = None
        self._expires_at = 0.0

    def get_token(self) -> str:
        env_token = os.environ.get("PUBSUB_ACCESS_TOKEN", "").strip()
        if env_token:
            return env_token

        now = time.monotonic()
        if self._token and now < self._expires_at:
            return self._token

        result = subprocess.run(
            ["gcloud", "auth", "application-default", "print-access-token"],
            capture_output=True,
            text=True,
            check=True,
            timeout=15,
        )
        token = result.stdout.strip()
        if not token:
            raise RuntimeError("gcloud returned an empty access token.")
        self._token = token
        self._expires_at = now + self._ttl_seconds
        return token


def parse_telemetry_message(raw_payload: bytes) -> dict:
    """Parse and validate a telemetry JSON object from an MQTT message."""
    try:
        payload = json.loads(raw_payload.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError(f"Invalid JSON payload: {error}") from error

    if not isinstance(payload, dict):
        raise ValueError("Telemetry payload must be a JSON object.")

    missing = [field for field in REQUIRED_FIELDS if field not in payload]
    if missing:
        raise ValueError(f"Missing required fields: {', '.join(missing)}")

    device = payload["device"]
    if not isinstance(device, str) or not device.strip():
        raise ValueError("Field 'device' must be a non-empty string.")

    ts = payload["ts"]
    if isinstance(ts, bool) or not isinstance(ts, (int, float)) or not math.isfinite(ts) or ts <= 0:
        raise ValueError("Field 'ts' must be a positive finite epoch timestamp.")

    for field in NUMERIC_FIELDS:
        value = payload[field]
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
            raise ValueError(f"Field '{field}' must be a finite number.")

    for field in OPTIONAL_NUMERIC_FIELDS:
        if field in payload and payload[field] is not None:
            value = payload[field]
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                raise ValueError(f"Field '{field}' must be a finite number.")

    return payload


def build_pubsub_request_body(payload: dict) -> dict:
    """Encode a telemetry dict into the Pub/Sub REST API publish format."""
    encoded = base64.b64encode(json.dumps(payload).encode("utf-8")).decode("ascii")
    return {
        "messages": [
            {
                "data": encoded,
                "attributes": {"device": str(payload["device"])},
            }
        ]
    }


def publish_to_pubsub(
    project_id: str,
    topic_name: str,
    payload: dict,
    access_token: str,
    timeout: int = 10,
) -> dict:
    """Publish one telemetry payload to a Google Cloud Pub/Sub topic via REST."""
    url = f"https://pubsub.googleapis.com/v1/projects/{project_id}/topics/{topic_name}:publish"
    body = json.dumps(build_pubsub_request_body(payload)).encode("utf-8")
    request = urllib.request.Request(
        url,
        data=body,
        headers={
            "Authorization": f"Bearer {access_token}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace")
        error.close()
        if error.code == 401:
            raise PubSubAuthError(f"Pub/Sub API rejected token (HTTP 401): {detail}") from error
        raise RuntimeError(f"Pub/Sub API returned HTTP {error.code}: {detail}") from error
    except urllib.error.URLError as error:
        raise RuntimeError(f"Pub/Sub API request failed: {error.reason}") from error


def publish_with_auth_retry(
    project_id: str,
    topic_name: str,
    payload: dict,
    token_cache: TokenCache,
    publisher=publish_to_pubsub,
) -> dict:
    """Publish to Pub/Sub and retry once with a fresh token after HTTP 401."""
    token = token_cache.get_token()
    try:
        return publisher(project_id, topic_name, payload, token)
    except PubSubAuthError:
        logging.warning("Pub/Sub rejected cached token; refreshing token and retrying once.")
        token_cache.invalidate()
        fresh_token = token_cache.get_token()
        return publisher(project_id, topic_name, payload, fresh_token)


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

    mqtt_host = os.environ.get("EDGE_MQTT_HOST", "127.0.0.1")
    mqtt_port = int(os.environ.get("EDGE_MQTT_PORT", "1884"))
    mqtt_topic = os.environ.get("EDGE_MQTT_TOPIC", "telemetry")
    project_id = os.environ.get("GCP_PROJECT_ID", "").strip()
    pubsub_topic = os.environ.get("PUBSUB_TOPIC", "telemetry")
    dry_run = os.environ.get("PUBSUB_DRY_RUN", "false").lower() == "true"

    if not dry_run and not project_id:
        raise SystemExit("Set GCP_PROJECT_ID or PUBSUB_DRY_RUN=true before starting the bridge.")

    token_cache = TokenCache()

    def on_connect(client, _userdata, _flags, reason_code, _properties=None):
        if reason_code != 0:
            logging.error("MQTT connection failed with code %s", reason_code)
            return
        logging.info("Connected to edge broker %s:%s, subscribing to %s", mqtt_host, mqtt_port, mqtt_topic)
        client.subscribe(mqtt_topic, qos=1)

    def on_disconnect(_client, _userdata, _disconnect_flags, reason_code, _properties=None):
        if reason_code != 0:
            logging.warning("Disconnected from edge broker (code %s); will retry.", reason_code)
        else:
            logging.info("Disconnected from edge broker.")

    def on_connect_fail(_client, _userdata):
        logging.warning("Failed to reach edge broker %s:%s; retrying.", mqtt_host, mqtt_port)

    def on_message(_client, _userdata, message):
        try:
            payload = parse_telemetry_message(message.payload)
        except ValueError as error:
            logging.warning("Ignoring invalid MQTT message on %s: %s", message.topic, error)
            return

        if dry_run:
            logging.info("[DRY-RUN] Would publish to %s: %s", pubsub_topic, payload)
            return

        try:
            result = publish_with_auth_retry(project_id, pubsub_topic, payload, token_cache)
            logging.info("Published device=%s messageIds=%s", payload["device"], result.get("messageIds"))
        except Exception as error:
            logging.error("Failed to publish to Pub/Sub: %s", error)

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    client.on_connect = on_connect
    client.on_disconnect = on_disconnect
    client.on_connect_fail = on_connect_fail
    client.on_message = on_message
    client.connect(mqtt_host, mqtt_port, keepalive=30)
    client.loop_forever()


if __name__ == "__main__":
    main()
