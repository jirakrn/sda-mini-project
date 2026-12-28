"""Unit tests for the ThingsBoard multi-user customer isolation setup script."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import threading
import unittest
import urllib.parse

from scripts.setup_customers import (
    NULL_UUID,
    extract_activate_token,
    main as setup_customers_main,
    resolve_customer_password,
)


class _FakeRbacState:
    def __init__(self) -> None:
        self.devices: dict[str, dict[str, object]] = {}
        self.tokens: dict[str, str] = {}
        self.attributes: dict[str, dict[str, object]] = {}
        self.dashboards: dict[str, dict[str, object]] = {}
        self.customers: dict[str, dict[str, object]] = {}
        self.users: dict[str, dict[str, object]] = {}
        self.user_passwords: dict[str, str] = {"tenant@thingsboard.org": "tenant"}
        self.pending_tokens: dict[str, str] = {}
        self.customer_dashboards: dict[str, set[str]] = {}
        self.next_id = 1


def _make_rbac_handler(state: _FakeRbacState):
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

        def _send_text(self, status: int, text: str) -> None:
            raw = text.encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _read_json(self) -> dict[str, object]:
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length > 0 else b"{}"
            return json.loads(raw.decode("utf-8"))

        def _auth_role(self) -> tuple[str | None, str | None]:
            header = self.headers.get("X-Authorization", "")
            if header == "Bearer admin-jwt":
                return "ADMIN", None
            if header.startswith("Bearer customer-jwt:"):
                return "CUSTOMER", header.split(":", 1)[1]
            return None, None

        def do_POST(self):
            parsed = urllib.parse.urlparse(self.path)

            if parsed.path == "/api/auth/login":
                payload = self._read_json()
                email = str(payload.get("username", ""))
                pw = str(payload.get("password", ""))
                if state.user_passwords.get(email) != pw:
                    self._send_json(401, {"message": "Invalid credentials"})
                    return
                if email == "tenant@thingsboard.org":
                    self._send_json(200, {"token": "admin-jwt"})
                    return
                for user in state.users.values():
                    if user["email"] == email:
                        cust_id = user["customerId"]["id"]
                        self._send_json(200, {"token": f"customer-jwt:{cust_id}"})
                        return
                self._send_json(401, {"message": "Unauthorized"})
                return

            if parsed.path == "/api/noauth/activate":
                payload = self._read_json()
                act_token = str(payload.get("activateToken", ""))
                email = state.pending_tokens.pop(act_token, None)
                if not email:
                    self._send_json(400, {"message": "Invalid token"})
                    return
                state.user_passwords[email] = str(payload.get("password", ""))
                self._send_json(200, {"token": "activated"})
                return

            role, _ = self._auth_role()
            if role != "ADMIN":
                self._send_json(403, {"message": "Forbidden"})
                return

            if parsed.path == "/api/device":
                payload = self._read_json()
                dev_id = f"dev-{state.next_id:03d}"
                state.next_id += 1
                device = {
                    "id": {"id": dev_id, "entityType": "DEVICE"},
                    "name": str(payload["name"]),
                    "type": str(payload.get("type", "iot-sensor")),
                    "customerId": {"id": NULL_UUID, "entityType": "CUSTOMER"},
                }
                state.devices[dev_id] = device
                state.tokens[dev_id] = f"tok-{dev_id}"
                self._send_json(200, device)
                return

            if parsed.path.startswith("/api/plugins/telemetry/DEVICE/") and parsed.path.endswith(
                "/SERVER_SCOPE"
            ):
                dev_id = parsed.path.split("/")[5]
                state.attributes.setdefault(dev_id, {}).update(self._read_json())
                self._send_json(200, {})
                return

            if parsed.path == "/api/dashboard":
                payload = self._read_json()
                dash_id = (
                    payload["id"]["id"]
                    if "id" in payload
                    else f"dash-{len(state.dashboards) + 1:03d}"
                )
                saved = {
                    "id": {"id": dash_id, "entityType": "DASHBOARD"},
                    "title": payload["title"],
                    "configuration": payload["configuration"],
                    "version": int(payload.get("version", 0)) + 1,
                }
                state.dashboards[dash_id] = saved
                self._send_json(200, saved)
                return

            if parsed.path == "/api/customer":
                payload = self._read_json()
                cust_id = f"cust-{state.next_id:03d}"
                state.next_id += 1
                customer = {
                    "id": {"id": cust_id, "entityType": "CUSTOMER"},
                    "title": str(payload["title"]),
                }
                state.customers[cust_id] = customer
                self._send_json(200, customer)
                return

            if parsed.path == "/api/user":
                payload = self._read_json()
                if "id" in payload:
                    user_id = str(payload["id"]["id"])
                    state.users[user_id] = payload
                    self._send_json(200, payload)
                    return
                user_id = f"user-{state.next_id:03d}"
                state.next_id += 1
                user = dict(payload)
                user["id"] = {"id": user_id, "entityType": "USER"}
                state.users[user_id] = user
                state.pending_tokens[f"act-{user_id}"] = str(user["email"])
                self._send_json(200, user)
                return

            parts = parsed.path.strip("/").split("/")
            if len(parts) == 5 and parts[0] == "api" and parts[1] == "customer" and parts[3] == "device":
                cust_id, dev_id = parts[2], parts[4]
                state.devices[dev_id]["customerId"] = {"id": cust_id, "entityType": "CUSTOMER"}
                self._send_json(200, state.devices[dev_id])
                return

            if len(parts) == 5 and parts[0] == "api" and parts[1] == "customer" and parts[3] == "dashboard":
                cust_id, dash_id = parts[2], parts[4]
                state.customer_dashboards.setdefault(cust_id, set()).add(dash_id)
                self._send_json(200, state.dashboards[dash_id])
                return

            self._send_json(404, {"message": "Not found"})

        def do_DELETE(self):
            role, _ = self._auth_role()
            if role != "ADMIN":
                self._send_json(403, {"message": "Forbidden"})
                return
            parts = urllib.parse.urlparse(self.path).path.strip("/").split("/")
            if len(parts) == 4 and parts[:3] == ["api", "customer", "device"]:
                dev_id = parts[3]
                state.devices[dev_id]["customerId"] = {"id": NULL_UUID, "entityType": "CUSTOMER"}
                self._send_json(200, state.devices[dev_id])
                return
            self._send_json(404, {"message": "Not found"})

        def do_GET(self):
            role, caller_cust = self._auth_role()
            if role is None:
                self._send_json(401, {"message": "Unauthorized"})
                return

            parsed = urllib.parse.urlparse(self.path)
            params = urllib.parse.parse_qs(parsed.query)
            parts = parsed.path.strip("/").split("/")

            if parsed.path == "/api/tenant/devices":
                if role != "ADMIN":
                    self._send_json(403, {"message": "Forbidden"})
                    return
                if "deviceName" in params:
                    name = params["deviceName"][0]
                    for dev in state.devices.values():
                        if dev["name"] == name:
                            self._send_json(200, dev)
                            return
                    self._send_json(404, {"message": "Not found"})
                    return
                dtype = params.get("type", [None])[0]
                items = [
                    d for d in state.devices.values() if dtype is None or d.get("type") == dtype
                ]
                self._send_json(200, {"data": items})
                return

            if len(parts) == 4 and parts[0] == "api" and parts[1] == "device" and parts[3] == "credentials":
                dev_id = parts[2]
                self._send_json(200, {"credentialsId": state.tokens[dev_id]})
                return

            if len(parts) == 3 and parts[0] == "api" and parts[1] == "device":
                dev_id = parts[2]
                dev = state.devices.get(dev_id)
                if dev is None:
                    self._send_json(404, {"message": "Not found"})
                    return
                if role == "CUSTOMER" and dev["customerId"]["id"] != caller_cust:
                    self._send_json(403, {"message": "Forbidden"})
                    return
                self._send_json(200, dev)
                return

            if parsed.path == "/api/tenant/dashboards":
                search = params.get("textSearch", [""])[0]
                matches = [d for d in state.dashboards.values() if search in str(d["title"])]
                self._send_json(200, {"data": matches})
                return

            if len(parts) == 3 and parts[0] == "api" and parts[1] == "dashboard":
                self._send_json(200, state.dashboards[parts[2]])
                return

            if parsed.path == "/api/tenant/customers":
                title = params.get("customerTitle", [""])[0]
                for cust in state.customers.values():
                    if cust["title"] == title:
                        self._send_json(200, cust)
                        return
                self._send_json(404, {"message": "Not found"})
                return

            if len(parts) == 4 and parts[0] == "api" and parts[1] == "customer" and parts[3] == "users":
                cust_id = parts[2]
                users = [u for u in state.users.values() if u["customerId"]["id"] == cust_id]
                self._send_json(200, {"data": users})
                return

            if len(parts) == 4 and parts[0] == "api" and parts[1] == "customer" and parts[3] == "devices":
                cust_id = parts[2]
                if role == "CUSTOMER" and caller_cust != cust_id:
                    self._send_json(403, {"message": "Forbidden"})
                    return
                devs = [d for d in state.devices.values() if d["customerId"]["id"] == cust_id]
                self._send_json(200, {"data": devs})
                return

            if len(parts) == 4 and parts[0] == "api" and parts[1] == "user" and parts[3] == "activationLink":
                user_id = parts[2]
                act_tok = f"act-{user_id}"
                if act_tok not in state.pending_tokens:
                    self._send_json(400, {"message": "Already activated"})
                    return
                self._send_text(
                    200,
                    f"https://iot.example.com/signup/activate?activateToken={act_tok}",
                )
                return

            self._send_json(404, {"message": "Not found"})

    return Handler


class CustomerSetupTest(unittest.TestCase):
    def setUp(self) -> None:
        self.state = _FakeRbacState()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), _make_rbac_handler(self.state))
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base_url = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)

    def test_resolve_customer_password_requires_explicit_value_for_remote_url(self) -> None:
        self.assertEqual(resolve_customer_password("http://localhost:9090", ""), "customer")
        self.assertEqual(
            resolve_customer_password("https://iot.example.com", "StrongPass1!"),
            "StrongPass1!",
        )
        with self.assertRaises(ValueError):
            resolve_customer_password("https://iot.example.com", "")

    def test_extract_activate_token_parses_query(self) -> None:
        token = extract_activate_token(
            "https://iot.example.com/signup/activate?activateToken=abc123XYZ"
        )
        self.assertEqual(token, "abc123XYZ")
        with self.assertRaises(RuntimeError):
            extract_activate_token("https://iot.example.com/signup/activate")

    def test_setup_customers_is_idempotent_and_enforces_device_isolation(self) -> None:
        argv = [
            "--tb-url",
            self.base_url,
            "--customer-title",
            "SDA Customer 1",
            "--customer-email",
            "user1@sda.local",
            "--customer-password",
            "UserOnePass123",
            "--devices",
            "2",
            "--assign-count",
            "1",
        ]
        self.assertEqual(setup_customers_main(argv), 0)
        # Re-run to verify idempotency with already-activated user and assigned devices.
        self.assertEqual(setup_customers_main(argv), 0)

        self.assertEqual(len(self.state.customers), 1)
        self.assertEqual(len(self.state.users), 1)
        cust_id = next(iter(self.state.customers))
        self.assertEqual(len(self.state.customer_dashboards[cust_id]), 1)

        by_name = {d["name"]: d for d in self.state.devices.values()}
        self.assertEqual(by_name["iot-sensor-01"]["customerId"]["id"], cust_id)
        self.assertEqual(by_name["iot-sensor-02"]["customerId"]["id"], NULL_UUID)


if __name__ == "__main__":
    unittest.main()
