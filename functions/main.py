"""Cloud Function that validates Pub/Sub telemetry and forwards it to ThingsBoard."""

import base64
import json
import logging
import math
import os
import urllib.error
import urllib.request

try:
    import functions_framework
except ImportError:  # Local unit tests run without the Cloud Functions runtime package.

    class _FallbackFramework:
        @staticmethod
        def cloud_event(func):
            return func

    functions_framework = _FallbackFramework()

REQUIRED_FIELDS = ("device", "ts", "temperature", "humidity", "battery")
NUMERIC_FIELDS = ("temperature", "humidity", "battery")
OPTIONAL_NUMERIC_FIELDS = ("co2", "pm25", "pressure", "rssi")


def decode_pubsub_payload(cloud_event_data: dict) -> dict:
    """Decode a base64-encoded JSON object from a Pub/Sub CloudEvent payload."""
    message = cloud_event_data.get("message")
    if not isinstance(message, dict) or not message.get("data"):
        raise ValueError("Pub/Sub message is missing a base64 data field.")

    try:
        raw_bytes = base64.b64decode(message["data"], validate=True)
        payload = json.loads(raw_bytes.decode("utf-8"))
    except (ValueError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError(f"Invalid JSON telemetry payload: {error}") from error

    if not isinstance(payload, dict):
        raise ValueError("Telemetry payload must be a JSON object.")
    return payload


def validate_telemetry(payload: dict) -> tuple[str, dict]:
    """Validate required fields and return (device_name, thingsboard_body)."""
    missing = [field for field in REQUIRED_FIELDS if field not in payload]
    if missing:
        raise ValueError(f"Missing required telemetry fields: {', '.join(missing)}")

    device = payload["device"]
    if not isinstance(device, str) or not device.strip():
        raise ValueError("Field 'device' must be a non-empty string.")

    ts = payload["ts"]
    if isinstance(ts, bool) or not isinstance(ts, (int, float)) or not math.isfinite(ts) or ts <= 0:
        raise ValueError("Field 'ts' must be a positive finite epoch timestamp.")

    values = {}
    for field in NUMERIC_FIELDS:
        value = payload[field]
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
            raise ValueError(f"Field '{field}' must be a finite number.")
        values[field] = value

    for field in OPTIONAL_NUMERIC_FIELDS:
        if field in payload and payload[field] is not None:
            value = payload[field]
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                raise ValueError(f"Field '{field}' must be a finite number.")
            values[field] = value

    # Convert Unix seconds to milliseconds when needed by ThingsBoard.
    ts_ms = int(ts * 1000) if ts < 1_000_000_000_000 else int(ts)
    return device.strip(), {"ts": ts_ms, "values": values}


def load_device_tokens(raw_tokens: str | None = None) -> dict[str, str]:
    """Parse the JSON map of device names to ThingsBoard access tokens."""
    source = raw_tokens if raw_tokens is not None else os.environ.get("TB_DEVICE_TOKENS", "{}")
    try:
        parsed = json.loads(source)
    except json.JSONDecodeError as error:
        raise RuntimeError(f"TB_DEVICE_TOKENS is not valid JSON: {error}") from error

    if not isinstance(parsed, dict):
        raise RuntimeError("TB_DEVICE_TOKENS must be a JSON object.")
    return {
        k: v.strip()
        for k, v in parsed.items()
        if isinstance(k, str) and isinstance(v, str) and v.strip()
    }


def post_telemetry(base_url: str, access_token: str, body: dict, timeout: int = 10) -> int:
    """Send a validated telemetry payload to the ThingsBoard device HTTP API."""
    url = f"{base_url.rstrip('/')}/api/v1/{access_token}/telemetry"
    request = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.status
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace")
        error.close()
        raise RuntimeError(f"ThingsBoard API returned HTTP {error.code}: {detail}") from error
    except urllib.error.URLError as error:
        raise RuntimeError(f"ThingsBoard API request failed: {error.reason}") from error


def process_event_data(
    cloud_event_data: dict,
    base_url: str | None = None,
    raw_tokens: str | None = None,
    sender=post_telemetry,
) -> bool:
    """Validate one Pub/Sub event and forward valid telemetry to ThingsBoard."""
    try:
        payload = decode_pubsub_payload(cloud_event_data)
        device, body = validate_telemetry(payload)
    except ValueError as error:
        logging.warning("Dropping invalid telemetry message: %s", error)
        return False

    tokens = load_device_tokens(raw_tokens)
    access_token = tokens.get(device)
    if not access_token:
        logging.warning("Dropping telemetry for unknown device '%s'.", device)
        return False

    target_url = base_url or os.environ.get("TB_BASE_URL", "")
    if not target_url:
        raise RuntimeError("TB_BASE_URL is not configured.")

    sender(target_url, access_token, body)
    return True


@functions_framework.cloud_event
def ingest_telemetry(cloud_event) -> None:
    """CloudEvent entry point triggered by Google Cloud Pub/Sub."""
    process_event_data(cloud_event.data)
