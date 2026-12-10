"""Functional checks for the ThingsBoard stack. Use the standard library only."""

import json
import os
import unittest
import urllib.error
import urllib.request

BASE_URL = os.environ.get("TB_BASE_URL", "http://localhost:9090")
ADMIN_USER = os.environ.get("TB_ADMIN_USER", "sysadmin@thingsboard.org")
ADMIN_PASSWORD = os.environ.get("TB_ADMIN_PASSWORD", "sysadmin")
TIMEOUT_SECONDS = 10


def get(path):
    with urllib.request.urlopen(BASE_URL + path, timeout=TIMEOUT_SECONDS) as response:
        return response.status, response.read()


def post_json(path, payload):
    request = urllib.request.Request(
        BASE_URL + path,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
        return response.status, json.loads(response.read())


class StackTest(unittest.TestCase):
    def test_web_ui_responds(self):
        status, body = get("/")
        self.assertEqual(status, 200)
        self.assertIn(b"<html", body.lower())

    def test_rest_health_route_responds(self):
        # The endpoint is protected. HTTP 401 confirms that the route responds.
        try:
            status, _ = get("/api/health")
        except urllib.error.HTTPError as error:
            status = error.code
            error.close()
        self.assertIn(status, (200, 401))

    def test_admin_login_returns_token(self):
        try:
            status, body = post_json(
                "/api/auth/login",
                {"username": ADMIN_USER, "password": ADMIN_PASSWORD},
            )
        except urllib.error.HTTPError as error:
            status = error.code
            error.close()
            self.fail(
                f"Admin login returned HTTP {status}. "
                "Set TB_ADMIN_USER and TB_ADMIN_PASSWORD for this environment."
            )
        self.assertEqual(status, 200)
        self.assertTrue(body.get("token"))


if __name__ == "__main__":
    unittest.main()
