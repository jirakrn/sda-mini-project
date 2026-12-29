#!/usr/bin/env python3
"""Forward telemetry JSON messages from the edge MQTT broker to Google Cloud Pub/Sub."""

import base64
from concurrent.futures import ThreadPoolExecutor
import json
import logging
import math
import os
import queue
import signal
import subprocess
import threading
import time
import urllib.error
import urllib.request

import paho.mqtt.client as mqtt

REQUIRED_FIELDS = ("device", "ts", "temperature", "humidity", "battery")
NUMERIC_FIELDS = ("temperature", "humidity", "battery")
OPTIONAL_NUMERIC_FIELDS = ("co2", "pm25", "pressure", "rssi")
GCE_METADATA_TOKEN_URL = (
    "http://metadata.google.internal/computeMetadata/v1/"
    "instance/service-accounts/default/token"
)


class PubSubAuthError(RuntimeError):
    """Raised when Google Cloud Pub/Sub rejects an OAuth bearer token (HTTP 401)."""


def fetch_gce_metadata_token(timeout: int = 3) -> str:
    """Fetch an OAuth access token from the GCE instance metadata server."""
    request = urllib.request.Request(
        GCE_METADATA_TOKEN_URL,
        headers={"Metadata-Flavor": "Google"},
        method="GET",
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        data = json.loads(response.read().decode("utf-8"))
    token = str(data.get("access_token", "")).strip()
    if not token:
        raise RuntimeError("GCE metadata server returned an empty access token.")
    return token


class TokenCache:
    """Thread-safe cache for Google Cloud OAuth access tokens."""

    def __init__(self, ttl_seconds: int = 3000) -> None:
        self._token: str | None = None
        self._expires_at: float = 0.0
        self._ttl_seconds = ttl_seconds
        self._lock = threading.Lock()

    def invalidate(self) -> None:
        """Clear the cached OAuth token so the next call fetches a fresh token."""
        with self._lock:
            self._token = None
            self._expires_at = 0.0

    def get_token(self) -> str:
        env_token = os.environ.get("PUBSUB_ACCESS_TOKEN", "").strip()
        if env_token:
            return env_token

        with self._lock:
            now = time.monotonic()
            if self._token and now < self._expires_at:
                return self._token

            if os.environ.get("USE_GCE_METADATA", "").strip().lower() == "true":
                token = fetch_gce_metadata_token()
            else:
                try:
                    result = subprocess.run(
                        ["gcloud", "auth", "application-default", "print-access-token"],
                        capture_output=True,
                        text=True,
                        check=True,
                        timeout=15,
                    )
                    token = result.stdout.strip()
                except (FileNotFoundError, subprocess.SubprocessError):
                    # Fall back to the GCE metadata server when running on a cloud VM.
                    try:
                        token = fetch_gce_metadata_token()
                    except Exception as metadata_error:
                        raise RuntimeError(
                            "Could not acquire Pub/Sub token from gcloud or GCE metadata server."
                        ) from metadata_error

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


def build_pubsub_batch_request_body(payloads: list[dict]) -> dict:
    """Encode a non-empty list of telemetry dicts into one Pub/Sub REST publish body."""
    if not payloads:
        raise ValueError("Pub/Sub batch must contain at least one payload.")
    if len(payloads) > 1000:
        raise ValueError("Pub/Sub REST publish supports at most 1000 messages per batch.")
    messages = []
    for payload in payloads:
        encoded = base64.b64encode(json.dumps(payload).encode("utf-8")).decode("ascii")
        messages.append(
            {
                "data": encoded,
                "attributes": {"device": str(payload["device"])},
            }
        )
    return {"messages": messages}


def build_pubsub_request_body(payload: dict) -> dict:
    """Encode one telemetry dict into the Pub/Sub REST API publish format."""
    return build_pubsub_batch_request_body([payload])


def publish_batch_to_pubsub(
    project_id: str,
    topic_name: str,
    payloads: list[dict],
    access_token: str,
    timeout: int = 10,
) -> dict:
    """Publish a batch of telemetry payloads to a Google Cloud Pub/Sub topic via REST."""
    url = f"https://pubsub.googleapis.com/v1/projects/{project_id}/topics/{topic_name}:publish"
    body = json.dumps(build_pubsub_batch_request_body(payloads)).encode("utf-8")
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


def publish_to_pubsub(
    project_id: str,
    topic_name: str,
    payload: dict,
    access_token: str,
    timeout: int = 10,
) -> dict:
    """Publish one telemetry payload to a Google Cloud Pub/Sub topic via REST."""
    return publish_batch_to_pubsub(project_id, topic_name, [payload], access_token, timeout=timeout)


def publish_batch_with_auth_retry(
    project_id: str,
    topic_name: str,
    payloads: list[dict],
    token_cache: TokenCache,
    publisher=publish_batch_to_pubsub,
) -> dict:
    """Publish a batch to Pub/Sub and retry once with a fresh token after HTTP 401."""
    token = token_cache.get_token()
    try:
        return publisher(project_id, topic_name, payloads, token)
    except PubSubAuthError:
        logging.warning("Pub/Sub rejected cached token; refreshing token and retrying once.")
        token_cache.invalidate()
        fresh_token = token_cache.get_token()
        return publisher(project_id, topic_name, payloads, fresh_token)


def publish_with_auth_retry(
    project_id: str,
    topic_name: str,
    payload: dict,
    token_cache: TokenCache,
    publisher=publish_to_pubsub,
) -> dict:
    """Publish one message to Pub/Sub and retry once with a fresh token after HTTP 401."""
    token = token_cache.get_token()
    try:
        return publisher(project_id, topic_name, payload, token)
    except PubSubAuthError:
        logging.warning("Pub/Sub rejected cached token; refreshing token and retrying once.")
        token_cache.invalidate()
        fresh_token = token_cache.get_token()
        return publisher(project_id, topic_name, payload, fresh_token)


class BatchPublisher:
    """Collect validated telemetry messages and flush them concurrently in batches."""

    def __init__(
        self,
        project_id: str,
        topic_name: str,
        token_cache: TokenCache,
        *,
        batch_size: int = 25,
        flush_interval_s: float = 0.1,
        max_workers: int = 4,
        max_queue_size: int = 5000,
        publisher=publish_batch_to_pubsub,
    ) -> None:
        if batch_size < 1 or batch_size > 1000:
            raise ValueError("batch_size must be between 1 and 1000.")
        if flush_interval_s <= 0:
            raise ValueError("flush_interval_s must be positive.")
        if max_workers < 1:
            raise ValueError("max_workers must be at least 1.")

        self._project_id = project_id
        self._topic_name = topic_name
        self._token_cache = token_cache
        self._batch_size = batch_size
        self._flush_interval_s = flush_interval_s
        self._publisher = publisher
        self._queue: queue.Queue[dict] = queue.Queue(maxsize=max_queue_size)
        self._stop_event = threading.Event()
        self._executor = ThreadPoolExecutor(max_workers=max_workers, thread_name_prefix="pubsub-pub")
        self._dispatch_thread = threading.Thread(
            target=self._run_loop, name="pubsub-batcher", daemon=True
        )
        self._stats_lock = threading.Lock()
        self.published_count = 0
        self.dropped_count = 0
        self.error_count = 0

    def start(self) -> None:
        """Start the background batch dispatcher thread."""
        self._dispatch_thread.start()

    def enqueue(self, payload: dict) -> bool:
        """Add one payload to the outbound queue without blocking the MQTT callback."""
        try:
            self._queue.put_nowait(payload)
            return True
        except queue.Full:
            with self._stats_lock:
                self.dropped_count += 1
            logging.warning("Edge bridge queue full; dropping message for device=%s", payload.get("device"))
            return False

    def _send_batch(self, batch: list[dict]) -> None:
        try:
            result = publish_batch_with_auth_retry(
                self._project_id,
                self._topic_name,
                batch,
                self._token_cache,
                publisher=self._publisher,
            )
            msg_ids = result.get("messageIds") or []
            with self._stats_lock:
                self.published_count += len(batch)
            logging.info("Published batch size=%d messageIds=%d", len(batch), len(msg_ids))
        except Exception as error:
            with self._stats_lock:
                self.error_count += len(batch)
            logging.error("Failed to publish batch of %d messages to Pub/Sub: %s", len(batch), error)

    def _drain_batch(self) -> list[dict]:
        batch: list[dict] = []
        deadline = time.monotonic() + self._flush_interval_s
        while len(batch) < self._batch_size:
            remaining = deadline - time.monotonic()
            if remaining <= 0 and batch:
                break
            timeout = min(max(remaining, 0.01), 0.1) if batch else self._flush_interval_s
            try:
                item = self._queue.get(timeout=timeout)
                batch.append(item)
            except queue.Empty:
                if batch or self._stop_event.is_set():
                    break
        return batch

    def _run_loop(self) -> None:
        while not self._stop_event.is_set() or not self._queue.empty():
            batch = self._drain_batch()
            if batch:
                self._executor.submit(self._send_batch, batch)

    def stop(self, timeout: float = 10.0) -> None:
        """Flush queued messages and shut down worker threads."""
        self._stop_event.set()
        if self._dispatch_thread.is_alive():
            self._dispatch_thread.join(timeout=timeout)
        self._executor.shutdown(wait=True)


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

    mqtt_host = os.environ.get("EDGE_MQTT_HOST", "127.0.0.1")
    mqtt_port = int(os.environ.get("EDGE_MQTT_PORT", "1884"))
    mqtt_topic = os.environ.get("EDGE_MQTT_TOPIC", "telemetry")
    project_id = os.environ.get("GCP_PROJECT_ID", "").strip()
    pubsub_topic = os.environ.get("PUBSUB_TOPIC", "telemetry")
    dry_run = os.environ.get("PUBSUB_DRY_RUN", "false").lower() == "true"
    batch_size = int(os.environ.get("EDGE_BRIDGE_BATCH_SIZE", "25"))
    flush_ms = float(os.environ.get("EDGE_BRIDGE_FLUSH_MS", "100"))
    workers = int(os.environ.get("EDGE_BRIDGE_WORKERS", "4"))

    if not dry_run and not project_id:
        raise SystemExit("Set GCP_PROJECT_ID or PUBSUB_DRY_RUN=true before starting the bridge.")

    token_cache = TokenCache()
    batcher: BatchPublisher | None = None
    if not dry_run:
        batcher = BatchPublisher(
            project_id,
            pubsub_topic,
            token_cache,
            batch_size=batch_size,
            flush_interval_s=flush_ms / 1000.0,
            max_workers=workers,
        )
        batcher.start()
        logging.info(
            "Batch publisher active (batch_size=%d, flush_ms=%.0f, workers=%d)",
            batch_size,
            flush_ms,
            workers,
        )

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

        if dry_run or batcher is None:
            logging.info("[DRY-RUN] Would publish to %s: %s", pubsub_topic, payload)
            return

        batcher.enqueue(payload)

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    client.on_connect = on_connect
    client.on_disconnect = on_disconnect
    client.on_connect_fail = on_connect_fail
    client.on_message = on_message

    def _handle_shutdown(_signum, _frame):
        client.disconnect()

    signal.signal(signal.SIGTERM, _handle_shutdown)
    signal.signal(signal.SIGINT, _handle_shutdown)

    client.connect(mqtt_host, mqtt_port, keepalive=30)
    try:
        client.loop_forever()
    finally:
        if batcher is not None:
            batcher.stop()


if __name__ == "__main__":
    main()
