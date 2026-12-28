"""Component tests for the edge IoT device simulator."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import ssl
import threading
import unittest
import urllib.parse

import paho.mqtt.client as mqtt

from simulator.runner import SimulatorConfig, create_mqtt_client, resolve_targets, run_simulation
from simulator.telemetry import SensorState, encode_payload
from simulator.thingsboard import (
    DeviceCredentials,
    ensure_dashboard,
    ensure_fleet,
    login,
)


class TelemetryTest(unittest.TestCase):
    def test_sensor_state_generates_expected_fields_and_bounds(self):
        state = SensorState.create("iot-sensor-01", seed=42)
        first = state.next_reading(timestamp_ms=1700000000000)
        second = state.next_reading(timestamp_ms=1700000002000)

        self.assertEqual(
            set(first.keys()),
            {
                "device",
                "ts",
                "temperature",
                "humidity",
                "battery",
                "co2",
                "pm25",
                "pressure",
                "rssi",
            },
        )
        self.assertEqual(first["device"], "iot-sensor-01")
        self.assertEqual(first["ts"], 1700000000000)
        self.assertGreaterEqual(first["temperature"], 10.0)
        self.assertLessEqual(first["temperature"], 45.0)
        self.assertGreaterEqual(first["humidity"], 20.0)
        self.assertLessEqual(first["humidity"], 95.0)
        self.assertGreaterEqual(first["battery"], 5.0)
        self.assertLessEqual(first["battery"], 100.0)
        self.assertLessEqual(second["battery"], first["battery"])
        self.assertGreaterEqual(first["co2"], 380.0)
        self.assertLessEqual(first["co2"], 2000.0)
        self.assertGreaterEqual(first["pm25"], 1.0)
        self.assertLessEqual(first["pm25"], 150.0)
        self.assertGreaterEqual(first["pressure"], 980.0)
        self.assertLessEqual(first["pressure"], 1040.0)
        self.assertGreaterEqual(first["rssi"], -95.0)
        self.assertLessEqual(first["rssi"], -35.0)

    def test_encode_payload_supports_thingsboard_and_raw_formats(self):
        sample = {
            "device": "iot-sensor-01",
            "ts": 1700000000123,
            "temperature": 25.4,
            "humidity": 55.2,
            "battery": 97.5,
        }
        tb_payload = json.loads(encode_payload(sample, "thingsboard"))
        self.assertEqual(tb_payload["ts"], 1700000000123)
        self.assertEqual(
            tb_payload["values"],
            {
                "device": "iot-sensor-01",
                "temperature": 25.4,
                "humidity": 55.2,
                "battery": 97.5,
            },
        )

        raw_payload = json.loads(encode_payload(sample, "raw"))
        self.assertEqual(raw_payload, sample)

        with self.assertRaises(ValueError):
            encode_payload(sample, "unknown")


class _FakeThingsBoardState:
    def __init__(self):
        self.devices: dict[str, dict[str, object]] = {
            "iot-sensor-01": {
                "id": {"id": "dev-001", "entityType": "DEVICE"},
                "name": "iot-sensor-01",
                "type": "iot-sensor",
            }
        }
        self.tokens: dict[str, str] = {"dev-001": "token-existing-001"}
        self.attributes: dict[str, dict[str, object]] = {}
        self.dashboards: dict[str, dict[str, object]] = {}
        self.next_id = 2


def _make_handler(state: _FakeThingsBoardState):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format, *args):  # noqa: A002
            return

        def _send_json(self, status: int, body: object) -> None:
            raw = json.dumps(body).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _read_json(self) -> dict[str, object]:
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length > 0 else b"{}"
            return json.loads(raw.decode("utf-8"))

        def do_POST(self):
            if self.path == "/api/auth/login":
                payload = self._read_json()
                if payload.get("username") == "tenant@thingsboard.org":
                    self._send_json(200, {"token": "jwt-test-token"})
                else:
                    self._send_json(401, {"message": "Unauthorized"})
                return

            if self.headers.get("X-Authorization") != "Bearer jwt-test-token":
                self._send_json(401, {"message": "Unauthorized"})
                return

            if self.path == "/api/device":
                payload = self._read_json()
                name = str(payload["name"])
                dev_id = f"dev-{state.next_id:03d}"
                state.next_id += 1
                device = {
                    "id": {"id": dev_id, "entityType": "DEVICE"},
                    "name": name,
                    "type": payload.get("type", "default"),
                }
                state.devices[name] = device
                state.tokens[dev_id] = f"token-{dev_id}"
                self._send_json(200, device)
                return

            if self.path.startswith("/api/plugins/telemetry/DEVICE/") and self.path.endswith(
                "/SERVER_SCOPE"
            ):
                dev_id = self.path.split("/")[5]
                payload = self._read_json()
                state.attributes.setdefault(dev_id, {}).update(payload)
                self._send_json(200, {})
                return

            if self.path == "/api/dashboard":
                payload = self._read_json()
                if "id" in payload:
                    dash_id = payload["id"]["id"]
                else:
                    dash_id = f"dash-{len(state.dashboards) + 1:03d}"
                saved = {
                    "id": {"id": dash_id, "entityType": "DASHBOARD"},
                    "title": payload["title"],
                    "configuration": payload["configuration"],
                    "assignedCustomers": payload.get("assignedCustomers"),
                    "version": int(payload.get("version", 0)) + 1,
                }
                state.dashboards[dash_id] = saved
                self._send_json(200, saved)
                return

            self._send_json(404, {"message": "Not found"})

        def do_GET(self):
            if self.headers.get("X-Authorization") != "Bearer jwt-test-token":
                self._send_json(401, {"message": "Unauthorized"})
                return

            parsed = urllib.parse.urlparse(self.path)
            params = urllib.parse.parse_qs(parsed.query)

            if parsed.path == "/api/tenant/devices":
                name = params.get("deviceName", [""])[0]
                device = state.devices.get(name)
                if device is None:
                    self._send_json(404, {"message": "Device not found"})
                else:
                    self._send_json(200, device)
                return

            if parsed.path.startswith("/api/device/") and parsed.path.endswith("/credentials"):
                dev_id = parsed.path.split("/")[3]
                token = state.tokens.get(dev_id)
                if token is None:
                    self._send_json(404, {"message": "Credentials not found"})
                else:
                    self._send_json(200, {"credentialsId": token})
                return

            if parsed.path == "/api/tenant/dashboards":
                search = params.get("textSearch", [""])[0]
                matches = [
                    d for d in state.dashboards.values() if search in str(d.get("title", ""))
                ]
                self._send_json(200, {"data": matches})
                return

            if parsed.path.startswith("/api/dashboard/"):
                dash_id = parsed.path.split("/")[3]
                dashboard = state.dashboards.get(dash_id)
                if dashboard is None:
                    self._send_json(404, {"message": "Dashboard not found"})
                else:
                    self._send_json(200, dashboard)
                return

            self._send_json(404, {"message": "Not found"})

    return Handler


class ProvisioningAndDashboardTest(unittest.TestCase):
    def setUp(self):
        self.state = _FakeThingsBoardState()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), _make_handler(self.state))
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base_url = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)

    def test_ensure_fleet_and_dashboard_are_idempotent(self):
        token = login(self.base_url, "tenant@thingsboard.org", "tenant")
        self.assertEqual(token, "jwt-test-token")

        fleet = ensure_fleet(self.base_url, token, count=2, prefix="iot-sensor")
        self.assertEqual(len(fleet), 2)
        self.assertEqual(fleet[0].access_token, "token-existing-001")
        self.assertEqual(fleet[1].name, "iot-sensor-02")
        self.assertTrue(fleet[1].access_token.startswith("token-dev-"))
        self.assertEqual(self.state.attributes[fleet[0].device_id]["location"], "Lab-Room-101")
        self.assertEqual(self.state.attributes[fleet[1].device_id]["location"], "Server-Room-202")
        self.assertEqual(self.state.attributes[fleet[0].device_id]["model"], "ESP32-EnvSensor-v2")

        first_dash = ensure_dashboard(
            self.base_url, token, title="IoT Sensor Fleet", devices=fleet
        )
        # Simulate an assigned customer on the dashboard and ensure updates preserve it.
        assigned_customers = [{"customerId": {"id": "cust-1", "entityType": "CUSTOMER"}}]
        self.state.dashboards[first_dash["id"]["id"]]["assignedCustomers"] = assigned_customers
        second_dash = ensure_dashboard(
            self.base_url, token, title="IoT Sensor Fleet", devices=fleet
        )
        self.assertEqual(first_dash["id"]["id"], second_dash["id"]["id"])
        self.assertEqual(second_dash["version"], 2)
        self.assertEqual(second_dash["assignedCustomers"], assigned_customers)
        self.assertEqual(len(self.state.dashboards), 1)

        config = second_dash["configuration"]
        aliases = list(config["entityAliases"].values())
        self.assertEqual(aliases[0]["filter"]["type"], "deviceType")
        self.assertEqual(aliases[0]["filter"]["deviceType"], "iot-sensor")
        widget_types = {w["typeFullFqn"] for w in config["widgets"].values()}
        self.assertEqual(
            widget_types,
            {
                "system.cards.entities_table",
                "system.time_series_chart",
                "system.alarm_widgets.alarms_table",
            },
        )


class _FakePublishInfo:
    def __init__(self, rc=mqtt.MQTT_ERR_SUCCESS):
        self.rc = rc

    def wait_for_publish(self, timeout=10.0):
        return None


class _FakeMqttClient:
    def __init__(
        self,
        callback_api_version,
        client_id="",
        connect_rc=0,
        publish_rcs: list[int] | None = None,
    ):
        self.callback_api_version = callback_api_version
        self.client_id = client_id
        self.connect_rc = connect_rc
        self.publish_rcs = list(publish_rcs or [])
        self.on_connect = None
        self.username = None
        self.tls_args = None
        self.connected_to = None
        self.published: list[tuple[str, str, int]] = []
        self.disconnected = False
        self.loop_stopped = False

    def username_pw_set(self, username, password=None):
        self.username = username

    def tls_set(self, **kwargs):
        self.tls_args = kwargs

    def connect(self, host, port, keepalive=60):
        self.connected_to = (host, port, keepalive)

    def loop_start(self):
        if self.on_connect is not None:
            self.on_connect(self, None, None, self.connect_rc, None)

    def publish(self, topic, payload, qos=0):
        self.published.append((topic, payload, qos))
        rc = self.publish_rcs.pop(0) if self.publish_rcs else mqtt.MQTT_ERR_SUCCESS
        return _FakePublishInfo(rc=rc)

    def disconnect(self):
        self.disconnected = True

    def loop_stop(self):
        self.loop_stopped = True


class RunnerTest(unittest.TestCase):
    def test_config_resolves_local_and_cloud_defaults(self):
        local_cfg = SimulatorConfig(tb_url="http://localhost:9090", mode="local")
        self.assertEqual(local_cfg.resolved_mqtt_host(), "localhost")
        self.assertEqual(local_cfg.resolved_mqtt_port(), 1883)
        self.assertEqual(local_cfg.resolved_payload_format(), "thingsboard")

        cloud_cfg = SimulatorConfig(
            tb_url="https://iot.example.com",
            mode="cloud",
            topic="telemetry",
        )
        self.assertEqual(cloud_cfg.resolved_mqtt_host(), "iot.example.com")
        self.assertEqual(cloud_cfg.resolved_mqtt_port(), 8883)
        self.assertEqual(cloud_cfg.resolved_payload_format(), "raw")

    def test_create_mqtt_client_configures_tls_only_in_cloud_mode(self):
        local_client = create_mqtt_client(
            "iot-sensor-01",
            "tok-1",
            use_tls=False,
            client_factory=_FakeMqttClient,
        )
        self.assertEqual(local_client.username, "tok-1")
        self.assertIsNone(local_client.tls_args)

        cloud_client = create_mqtt_client(
            "iot-sensor-01",
            "tok-1",
            use_tls=True,
            ca_cert="/tmp/ca.pem",
            client_factory=_FakeMqttClient,
        )
        self.assertEqual(
            cloud_client.tls_args,
            {"ca_certs": "/tmp/ca.pem", "cert_reqs": ssl.CERT_REQUIRED},
        )

    def test_run_simulation_publishes_from_one_thread_per_device(self):
        clients: list[_FakeMqttClient] = []
        lock = threading.Lock()

        def factory(callback_api_version, client_id=""):
            client = _FakeMqttClient(callback_api_version, client_id=client_id)
            with lock:
                clients.append(client)
            return client

        targets = [
            DeviceCredentials("id-1", "iot-sensor-01", "tok-1"),
            DeviceCredentials("id-2", "iot-sensor-02", "tok-2"),
            DeviceCredentials("id-3", "iot-sensor-03", "tok-3"),
        ]
        config = SimulatorConfig(devices=3, interval=0.01, count=2, mode="local")
        results = run_simulation(config, targets=targets, client_factory=factory)

        self.assertEqual(len(results), 3)
        self.assertEqual([r.sent for r in results], [2, 2, 2])
        self.assertTrue(all(r.errors is None for r in results))
        self.assertEqual(len(clients), 3)
        for client in clients:
            self.assertEqual(client.connected_to, ("localhost", 1883, 30))
            self.assertTrue(client.disconnected)
            self.assertEqual(len(client.published), 2)
            for topic, raw_payload, qos in client.published:
                self.assertEqual(topic, "v1/devices/me/telemetry")
                self.assertEqual(qos, 1)
                decoded = json.loads(raw_payload)
                self.assertIn("ts", decoded)
                self.assertEqual(
                    set(decoded["values"].keys()),
                    {
                        "device",
                        "temperature",
                        "humidity",
                        "battery",
                        "co2",
                        "pm25",
                        "pressure",
                        "rssi",
                    },
                )

    def test_run_simulation_dry_run_requires_no_network(self):
        config = SimulatorConfig(devices=2, interval=0.01, count=3, dry_run=True)
        results = run_simulation(config)
        self.assertEqual([r.sent for r in results], [3, 3])
        self.assertTrue(all(r.errors is None for r in results))

    def test_run_simulation_fails_fast_when_connack_rejected(self):
        clients: list[_FakeMqttClient] = []

        def factory(callback_api_version, client_id=""):
            client = _FakeMqttClient(callback_api_version, client_id=client_id, connect_rc=5)
            clients.append(client)
            return client

        targets = [DeviceCredentials("id-1", "iot-sensor-01", "tok-1")]
        config = SimulatorConfig(devices=1, interval=0.01, count=2, mode="local")
        results = run_simulation(config, targets=targets, client_factory=factory)

        self.assertEqual(results[0].sent, 0)
        self.assertEqual(len(results[0].errors or []), 1)
        self.assertIn("rejected", results[0].errors[0])
        self.assertEqual(clients[0].published, [])
        self.assertTrue(clients[0].loop_stopped)

    def test_run_simulation_stops_after_three_consecutive_publish_errors(self):
        clients: list[_FakeMqttClient] = []

        def factory(callback_api_version, client_id=""):
            client = _FakeMqttClient(
                callback_api_version,
                client_id=client_id,
                publish_rcs=[
                    mqtt.MQTT_ERR_NO_CONN,
                    mqtt.MQTT_ERR_SUCCESS,
                    mqtt.MQTT_ERR_NO_CONN,
                    mqtt.MQTT_ERR_NO_CONN,
                    mqtt.MQTT_ERR_NO_CONN,
                ],
            )
            clients.append(client)
            return client

        targets = [DeviceCredentials("id-1", "iot-sensor-01", "tok-1")]
        config = SimulatorConfig(devices=1, interval=0.0, count=5, mode="local")
        results = run_simulation(config, targets=targets, client_factory=factory)

        self.assertEqual(results[0].sent, 1)
        self.assertEqual(len(results[0].errors or []), 4)
        self.assertEqual(len(clients[0].published), 5)
        self.assertTrue(clients[0].disconnected)

    def test_cloud_mode_rejects_default_credentials(self):
        config = SimulatorConfig(devices=1, mode="cloud", tb_url="https://iot.example.com")
        with self.assertRaises(ValueError):
            resolve_targets(config)


if __name__ == "__main__":
    unittest.main()
