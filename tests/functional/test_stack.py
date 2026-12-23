"""Check fresh startup and the ThingsBoard data path."""

import json
import os
import socket
import subprocess
import threading
import time
import unittest
import urllib.error
import urllib.request
import uuid

import paho.mqtt.client as mqtt

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ADMIN_USER = os.environ.get("TB_ADMIN_USER", "sysadmin@thingsboard.org")
ADMIN_PASSWORD = os.environ.get("TB_ADMIN_PASSWORD", "sysadmin")
TENANT_USER = os.environ.get("TB_TENANT_USER", "tenant@thingsboard.org")
TENANT_PASSWORD = os.environ.get("TB_TENANT_PASSWORD", "tenant")
TIMEOUT_SECONDS = 10


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def request_json(base_url, path, method="GET", payload=None, token=None):
    headers = {}
    data = None
    if payload is not None:
        data = json.dumps(payload).encode()
        headers["Content-Type"] = "application/json"
    if token:
        headers["X-Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(
        base_url + path, data=data, headers=headers, method=method
    )
    try:
        response = urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS)
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")
        raise AssertionError(f"{method} {path} returned HTTP {error.code}: {detail}") from error
    with response:
        body = response.read()
        return response.status, json.loads(body) if body else None


class FreshStackTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.project = f"functional-{uuid.uuid4().hex[:10]}"
        cls.http_port = free_port()
        cls.mqtt_port = free_port()
        cls.base_url = f"http://localhost:{cls.http_port}"
        cls.env = os.environ.copy()
        cls.env.update(
            COMPOSE_PROJECT_NAME=cls.project,
            TB_HTTP_PORT=str(cls.http_port),
            TB_MQTT_PORT=str(cls.mqtt_port),
        )

        def cleanup():
            subprocess.run(
                ["docker", "compose", "-p", cls.project, "-f", "compose.yaml", "down", "-v"],
                cwd=ROOT,
                env=cls.env,
                check=False,
                timeout=60,
            )

        cls.addClassCleanup(cleanup)
        result = subprocess.run(
            ["make", "up"], cwd=ROOT, env=cls.env, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=900,
        )
        if result.returncode:
            raise RuntimeError(f"Fresh stack failed to start:\n{result.stdout[-6000:]}")
        cls.first_start_output = result.stdout
        cls._wait_for_web()

    @classmethod
    def _wait_for_web(cls):
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline:
            try:
                with urllib.request.urlopen(cls.base_url + "/", timeout=2) as response:
                    if response.status == 200:
                        return
            except (OSError, urllib.error.URLError):
                time.sleep(2)
        raise RuntimeError("ThingsBoard web UI did not become ready in the fresh stack")

    def test_fresh_stack_initializes_database(self):
        self.assertIn("Initializing the ThingsBoard database", self.first_start_output)
        result = subprocess.run(
            ["docker", "compose", "-p", self.project, "exec", "-T", "postgres",
             "psql", "-U", "postgres", "-d", "thingsboard", "-tAc",
             "SELECT to_regclass('public.queue') IS NOT NULL"],
            cwd=ROOT, env=self.env, text=True, capture_output=True, check=True, timeout=20,
        )
        self.assertEqual(result.stdout.strip(), "t")

    def test_repeat_start_does_not_reinstall(self):
        result = subprocess.run(
            ["make", "up"], cwd=ROOT, env=self.env, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180,
        )
        self.assertEqual(result.returncode, 0, result.stdout[-6000:])
        self.assertNotIn("Initializing the ThingsBoard database", result.stdout)

    def test_admin_login(self):
        status, body = request_json(self.base_url, "/api/auth/login", "POST", {
            "username": ADMIN_USER,
            "password": ADMIN_PASSWORD,
        })
        self.assertEqual(status, 200)
        self.assertTrue(body.get("token"))

    def test_mqtt_telemetry_is_stored_and_read_back(self):
        _, login = request_json(self.base_url, "/api/auth/login", "POST", {
            "username": TENANT_USER,
            "password": TENANT_PASSWORD,
        })
        token = login["token"]
        device_name = f"functional-{uuid.uuid4().hex}"
        _, device = request_json(self.base_url, "/api/device", "POST", {
            "name": device_name,
            "type": "default",
        }, token)
        device_id = device["id"]["id"]
        _, credentials = request_json(
            self.base_url, f"/api/device/{device_id}/credentials", token=token
        )
        access_token = credentials["credentialsId"]
        key = "functional_probe"
        value = int(time.time() * 1000)

        connected = threading.Event()
        connect_errors = []

        def on_connect(_client, _userdata, _flags, reason_code, _properties=None):
            if reason_code == 0:
                connected.set()
            else:
                connect_errors.append(str(reason_code))
                connected.set()

        client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
        client.username_pw_set(access_token)
        client.on_connect = on_connect
        client.connect("127.0.0.1", self.mqtt_port, keepalive=10)
        client.loop_start()
        try:
            self.assertTrue(connected.wait(timeout=10), "MQTT client did not connect in time")
            self.assertEqual(connect_errors, [], f"MQTT connect failed: {connect_errors}")
            info = client.publish(
                "v1/devices/me/telemetry", json.dumps({key: value}), qos=1
            )
            info.wait_for_publish(timeout=10)
            self.assertEqual(info.rc, mqtt.MQTT_ERR_SUCCESS)
        finally:
            client.disconnect()
            client.loop_stop()

        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            _, values = request_json(
                self.base_url,
                f"/api/plugins/telemetry/DEVICE/{device_id}/values/timeseries?keys={key}",
                token=token,
            )
            samples = values.get(key, [])
            if samples and int(samples[0]["value"]) == value:
                return
            time.sleep(1)
        self.fail(f"ThingsBoard did not store MQTT telemetry {key}={value}")


if __name__ == "__main__":
    unittest.main()
