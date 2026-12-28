"""Unit tests for the Phase 2 edge MQTT-to-Pub/Sub bridge."""

import base64
import json
import subprocess
import unittest
from unittest import mock
from urllib.error import HTTPError

from scripts.edge_bridge import (
    PubSubAuthError,
    TokenCache,
    build_pubsub_request_body,
    parse_telemetry_message,
    publish_to_pubsub,
    publish_with_auth_retry,
)


def _sample_payload(**overrides) -> dict:
    payload = {
        "device": "sensor-01",
        "ts": 1734500000,
        "temperature": 24.5,
        "humidity": 60.0,
        "battery": 98,
    }
    payload.update(overrides)
    return payload


class EdgeBridgeTest(unittest.TestCase):
    def test_parse_valid_telemetry_message(self):
        raw = json.dumps(
            _sample_payload(co2=480.0, pm25=12.5, pressure=1012.3, rssi=-61.0)
        ).encode("utf-8")
        parsed = parse_telemetry_message(raw)
        self.assertEqual(parsed["device"], "sensor-01")
        self.assertEqual(parsed["temperature"], 24.5)
        self.assertEqual(parsed["co2"], 480.0)
        self.assertEqual(parsed["rssi"], -61.0)

    def test_parse_invalid_json_raises(self):
        with self.assertRaises(ValueError):
            parse_telemetry_message(b"{invalid")

    def test_parse_missing_field_raises(self):
        raw = json.dumps({"device": "sensor-01", "ts": 1734500000}).encode("utf-8")
        with self.assertRaises(ValueError):
            parse_telemetry_message(raw)

    def test_parse_rejects_bad_types_and_non_finite_values(self):
        bad_cases = [
            _sample_payload(device=""),
            _sample_payload(device=123),
            _sample_payload(ts=-1),
            _sample_payload(ts=True),
            _sample_payload(temperature="hot"),
            _sample_payload(humidity=False),
            _sample_payload(battery=float("nan")),
            _sample_payload(temperature=float("inf")),
            _sample_payload(co2="bad"),
            _sample_payload(pm25=True),
            _sample_payload(pressure=float("nan")),
        ]
        for payload in bad_cases:
            with self.subTest(payload=payload):
                raw = json.dumps(payload, allow_nan=True).encode("utf-8")
                with self.assertRaises(ValueError):
                    parse_telemetry_message(raw)

    def test_build_pubsub_request_body_encodes_base64_and_attribute(self):
        payload = _sample_payload(device="sensor-02", temperature=28.0, humidity=70.0, battery=85)
        body = build_pubsub_request_body(payload)
        self.assertEqual(len(body["messages"]), 1)
        message = body["messages"][0]
        self.assertEqual(message["attributes"], {"device": "sensor-02"})
        decoded = json.loads(base64.b64decode(message["data"]).decode("utf-8"))
        self.assertEqual(decoded, payload)

    def test_token_cache_prefers_env_and_caches_and_invalidates(self):
        cache = TokenCache(ttl_seconds=60)
        with mock.patch.dict("os.environ", {"PUBSUB_ACCESS_TOKEN": "env-tok"}, clear=False):
            self.assertEqual(cache.get_token(), "env-tok")

        first = subprocess.CompletedProcess([], 0, stdout="tok-1\n")
        second = subprocess.CompletedProcess([], 0, stdout="tok-2\n")
        with mock.patch.dict("os.environ", {"PUBSUB_ACCESS_TOKEN": ""}, clear=False):
            with mock.patch("scripts.edge_bridge.subprocess.run", side_effect=[first, second]) as run:
                self.assertEqual(cache.get_token(), "tok-1")
                self.assertEqual(cache.get_token(), "tok-1")
                self.assertEqual(run.call_count, 1)
                cache.invalidate()
                self.assertEqual(cache.get_token(), "tok-2")
                self.assertEqual(run.call_count, 2)

    def test_publish_to_pubsub_distinguishes_401_and_500(self):
        auth_err = HTTPError("https://pubsub.example", 401, "Unauthorized", {}, None)
        with mock.patch("urllib.request.urlopen", side_effect=auth_err):
            with self.assertRaises(PubSubAuthError):
                publish_to_pubsub("proj", "telemetry", _sample_payload(), "bad-tok")

        server_err = HTTPError("https://pubsub.example", 500, "Server Error", {}, None)
        with mock.patch("urllib.request.urlopen", side_effect=server_err):
            with self.assertRaises(RuntimeError) as ctx:
                publish_to_pubsub("proj", "telemetry", _sample_payload(), "tok")
            self.assertNotIsInstance(ctx.exception, PubSubAuthError)

    def test_publish_with_auth_retry_invalidates_and_retries_once(self):
        cache = TokenCache(ttl_seconds=60)
        seen_tokens = []

        def fake_publisher(_proj, _topic, _payload, token):
            seen_tokens.append(token)
            if len(seen_tokens) == 1:
                raise PubSubAuthError("expired")
            return {"messageIds": ["123"]}

        first = subprocess.CompletedProcess([], 0, stdout="old-tok\n")
        second = subprocess.CompletedProcess([], 0, stdout="new-tok\n")
        with mock.patch.dict("os.environ", {"PUBSUB_ACCESS_TOKEN": ""}, clear=False):
            with mock.patch("scripts.edge_bridge.subprocess.run", side_effect=[first, second]):
                result = publish_with_auth_retry(
                    "proj", "telemetry", _sample_payload(), cache, publisher=fake_publisher
                )
        self.assertEqual(result, {"messageIds": ["123"]})
        self.assertEqual(seen_tokens, ["old-tok", "new-tok"])


if __name__ == "__main__":
    unittest.main()
