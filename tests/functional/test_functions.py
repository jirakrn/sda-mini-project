"""Unit tests for the Phase 2 Cloud Function telemetry handler."""

import base64
import json
import unittest
from unittest import mock

from functions.main import ingest_telemetry, load_device_tokens, post_telemetry, process_event_data


def make_pubsub_event(payload) -> dict:
    raw = (
        json.dumps(payload, allow_nan=True).encode("utf-8")
        if not isinstance(payload, bytes)
        else payload
    )
    return {"message": {"data": base64.b64encode(raw).decode("ascii")}}


class TelemetryFunctionTest(unittest.TestCase):
    def setUp(self):
        self.tokens = json.dumps({"sensor-01": "tok-abc-123"})
        self.base_url = "http://203.0.113.10"

    def test_valid_message_forwards_to_thingsboard(self):
        sent = []

        def fake_sender(url, token, body):
            sent.append((url, token, body))
            return 200

        event = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": 27.5,
                "humidity": 65.0,
                "battery": 92,
            }
        )
        ok = process_event_data(
            event, base_url=self.base_url, raw_tokens=self.tokens, sender=fake_sender
        )
        self.assertTrue(ok)
        self.assertEqual(len(sent), 1)
        self.assertEqual(sent[0][0], self.base_url)
        self.assertEqual(sent[0][1], "tok-abc-123")
        self.assertEqual(
            sent[0][2],
            {
                "ts": 1734500000000,
                "values": {"temperature": 27.5, "humidity": 65.0, "battery": 92},
            },
        )

    def test_optional_extended_fields_are_forwarded_and_validated(self):
        sent = []

        def fake_sender(url, token, body):
            sent.append((url, token, body))
            return 200

        event = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": 27.5,
                "humidity": 65.0,
                "battery": 92,
                "co2": 512.4,
                "pm25": 14.2,
                "pressure": 1013.25,
                "rssi": -58.0,
            }
        )
        ok = process_event_data(
            event, base_url=self.base_url, raw_tokens=self.tokens, sender=fake_sender
        )
        self.assertTrue(ok)
        self.assertEqual(
            sent[0][2]["values"],
            {
                "temperature": 27.5,
                "humidity": 65.0,
                "battery": 92,
                "co2": 512.4,
                "pm25": 14.2,
                "pressure": 1013.25,
                "rssi": -58.0,
            },
        )

        bad_optional = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": 27.5,
                "humidity": 65.0,
                "battery": 92,
                "co2": "high",
            }
        )
        self.assertFalse(
            process_event_data(
                bad_optional, base_url=self.base_url, raw_tokens=self.tokens, sender=fake_sender
            )
        )
        self.assertEqual(len(sent), 1)

    def test_millisecond_timestamp_is_preserved(self):
        sent = []

        def fake_sender(_url, _token, body):
            sent.append(body)
            return 200

        event = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000123,
                "temperature": 25.0,
                "humidity": 50.0,
                "battery": 80,
            }
        )
        ok = process_event_data(
            event, base_url=self.base_url, raw_tokens=self.tokens, sender=fake_sender
        )
        self.assertTrue(ok)
        self.assertEqual(sent[0]["ts"], 1734500000123)

    def test_invalid_json_is_dropped_without_calling_api(self):
        sent = []
        event = make_pubsub_event(b"{not-json")
        ok = process_event_data(
            event, base_url=self.base_url, raw_tokens=self.tokens, sender=sent.append
        )
        self.assertFalse(ok)
        self.assertEqual(sent, [])

    def test_missing_required_field_is_dropped(self):
        sent = []
        event = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": 25.0,
                "humidity": 50.0,
            }
        )
        ok = process_event_data(
            event, base_url=self.base_url, raw_tokens=self.tokens, sender=sent.append
        )
        self.assertFalse(ok)
        self.assertEqual(sent, [])

    def test_non_numeric_reading_is_dropped(self):
        sent = []
        event = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": "hot",
                "humidity": 50.0,
                "battery": 80,
            }
        )
        ok = process_event_data(
            event, base_url=self.base_url, raw_tokens=self.tokens, sender=sent.append
        )
        self.assertFalse(ok)
        self.assertEqual(sent, [])

    def test_unknown_device_is_dropped(self):
        sent = []
        event = make_pubsub_event(
            {
                "device": "unknown-sensor",
                "ts": 1734500000,
                "temperature": 25.0,
                "humidity": 50.0,
                "battery": 80,
            }
        )
        ok = process_event_data(
            event, base_url=self.base_url, raw_tokens=self.tokens, sender=sent.append
        )
        self.assertFalse(ok)
        self.assertEqual(sent, [])

    def test_invalid_edge_values_are_dropped(self):
        bad_cases = [
            {"device": "", "ts": 1734500000, "temperature": 25.0, "humidity": 50.0, "battery": 80},
            {"device": 123, "ts": 1734500000, "temperature": 25.0, "humidity": 50.0, "battery": 80},
            {"device": "sensor-01", "ts": -5, "temperature": 25.0, "humidity": 50.0, "battery": 80},
            {"device": "sensor-01", "ts": True, "temperature": 25.0, "humidity": 50.0, "battery": 80},
            {"device": "sensor-01", "ts": float("inf"), "temperature": 25.0, "humidity": 50.0, "battery": 80},
            {"device": "sensor-01", "ts": 1734500000, "temperature": True, "humidity": 50.0, "battery": 80},
            {"device": "sensor-01", "ts": 1734500000, "temperature": float("nan"), "humidity": 50.0, "battery": 80},
            {"device": "sensor-01", "ts": 1734500000, "temperature": 25.0, "humidity": float("inf"), "battery": 80},
        ]
        for payload in bad_cases:
            with self.subTest(payload=payload):
                sent = []
                ok = process_event_data(
                    make_pubsub_event(payload),
                    base_url=self.base_url,
                    raw_tokens=self.tokens,
                    sender=sent.append,
                )
                self.assertFalse(ok)
                self.assertEqual(sent, [])

    def test_load_device_tokens_ignores_null_and_rejects_bad_json(self):
        tokens = load_device_tokens(json.dumps({"sensor-01": "tok-1", "sensor-02": None, "sensor-03": "  "}))
        self.assertEqual(tokens, {"sensor-01": "tok-1"})
        with self.assertRaises(RuntimeError):
            load_device_tokens("{bad-json")
        with self.assertRaises(RuntimeError):
            load_device_tokens('["not-an-object"]')

    def test_missing_base_url_raises_runtime_error(self):
        event = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": 25.0,
                "humidity": 50.0,
                "battery": 80,
            }
        )
        with mock.patch.dict("os.environ", {"TB_BASE_URL": ""}, clear=False):
            with self.assertRaises(RuntimeError):
                process_event_data(event, base_url=None, raw_tokens=self.tokens, sender=lambda *_: 200)

    def test_api_http_error_raises_runtime_error(self):
        error = mock.MagicMock()
        error.code = 502
        error.read.return_value = b"Bad Gateway"
        from urllib.error import HTTPError

        http_err = HTTPError(
            "http://203.0.113.10/api/v1/tok/telemetry", 502, "Bad Gateway", {}, error
        )
        with mock.patch("urllib.request.urlopen", side_effect=http_err):
            with self.assertRaises(RuntimeError):
                post_telemetry(self.base_url, "tok", {"ts": 1, "values": {}})

    def test_cloud_event_entrypoint_reads_environment(self):
        cloud_event = mock.MagicMock()
        cloud_event.data = make_pubsub_event(
            {
                "device": "sensor-01",
                "ts": 1734500000,
                "temperature": 26.0,
                "humidity": 55.0,
                "battery": 90,
            }
        )
        mock_response = mock.MagicMock()
        mock_response.status = 200
        mock_response.__enter__.return_value = mock_response
        with mock.patch.dict(
            "os.environ",
            {"TB_BASE_URL": self.base_url, "TB_DEVICE_TOKENS": self.tokens},
            clear=False,
        ):
            with mock.patch("urllib.request.urlopen", return_value=mock_response) as urlopen:
                ingest_telemetry(cloud_event)
                self.assertEqual(urlopen.call_count, 1)


if __name__ == "__main__":
    unittest.main()
