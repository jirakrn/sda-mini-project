"""Unit tests for the Phase 2 edge MQTT-to-Pub/Sub bridge."""

import base64
import json
import unittest

from scripts.edge_bridge import build_pubsub_request_body, parse_telemetry_message


class EdgeBridgeTest(unittest.TestCase):
    def test_parse_valid_telemetry_message(self):
        raw = json.dumps(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": 24.5,
                "humidity": 60.0,
                "battery": 98,
            }
        ).encode("utf-8")
        parsed = parse_telemetry_message(raw)
        self.assertEqual(parsed["device"], "sensor-01")
        self.assertEqual(parsed["temperature"], 24.5)

    def test_parse_invalid_json_raises(self):
        with self.assertRaises(ValueError):
            parse_telemetry_message(b"{invalid")

    def test_parse_missing_field_raises(self):
        raw = json.dumps({"device": "sensor-01", "ts": 1734500000}).encode("utf-8")
        with self.assertRaises(ValueError):
            parse_telemetry_message(raw)

    def test_build_pubsub_request_body_encodes_base64_and_attribute(self):
        payload = {
            "device": "sensor-02",
            "ts": 1734500000,
            "temperature": 28.0,
            "humidity": 70.0,
            "battery": 85,
        }
        body = build_pubsub_request_body(payload)
        self.assertEqual(len(body["messages"]), 1)
        message = body["messages"][0]
        self.assertEqual(message["attributes"], {"device": "sensor-02"})
        decoded = json.loads(base64.b64decode(message["data"]).decode("utf-8"))
        self.assertEqual(decoded, payload)


if __name__ == "__main__":
    unittest.main()
