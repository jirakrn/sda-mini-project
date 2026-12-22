"""Phase 3 checks for TLS proxy config, Terraform firewall rules, and multi-user access."""

import json
import os
import unittest
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class SecurityConfigTest(unittest.TestCase):
    def test_nginx_template_enforces_tls_and_redirect(self):
        template = (ROOT / "proxy" / "nginx.conf.template").read_text(encoding="utf-8")
        self.assertIn("return 301 https://$host$request_uri;", template)
        self.assertIn("ssl_protocols       TLSv1.2 TLSv1.3;", template)
        self.assertIn("Strict-Transport-Security", template)
        self.assertIn("X-Content-Type-Options", template)
        self.assertIn("X-Frame-Options", template)
        self.assertIn("listen 8883 ssl;", template)
        self.assertIn("server thingsboard:1883;", template)

    def test_cloud_compose_hides_plain_thingsboard_ports(self):
        cloud_compose = (ROOT / "compose.cloud.yaml").read_text(encoding="utf-8")
        self.assertIn('"127.0.0.1:8080:8080"', cloud_compose)
        self.assertIn('"127.0.0.1:1883:1883"', cloud_compose)
        self.assertIn('"80:80"', cloud_compose)
        self.assertIn('"443:443"', cloud_compose)
        self.assertIn('"8883:8883"', cloud_compose)
        self.assertIn("/etc/letsencrypt:/etc/letsencrypt:ro", cloud_compose)

    def test_terraform_closes_plain_mqtt_when_tls_enabled(self):
        main_tf = (ROOT / "terraform" / "main.tf").read_text(encoding="utf-8")
        variables_tf = (ROOT / "terraform" / "variables.tf").read_text(encoding="utf-8")
        self.assertIn('mqtt_ports       = var.enable_tls ? ["8883"] : ["1883", "8883"]', main_tf)
        self.assertIn('variable "enable_tls"', variables_tf)
        self.assertIn('default     = true', variables_tf)


@unittest.skipUnless(
    os.environ.get("TB_SECURITY_URL"),
    "Set TB_SECURITY_URL=https://<domain> to run live TLS and multi-user checks.",
)
class LiveSecurityTest(unittest.TestCase):
    def setUp(self):
        self.https_url = os.environ["TB_SECURITY_URL"].rstrip("/")
        self.http_url = self.https_url.replace("https://", "http://", 1)
        self.customer_user = os.environ.get("TB_CUSTOMER_USER", "customer@thingsboard.org")
        self.customer_password = os.environ.get("TB_CUSTOMER_PASSWORD", "")

    def test_http_redirects_to_https(self):
        opener = urllib.request.build_opener(_NoRedirect)
        try:
            opener.open(self.http_url + "/", timeout=10)
            self.fail("Expected HTTP to redirect to HTTPS.")
        except urllib.error.HTTPError as error:
            self.assertIn(error.code, (301, 308))
            location = error.headers.get("Location", "")
            self.assertTrue(location.startswith("https://"), f"Unexpected redirect: {location}")

    def test_https_endpoint_responds_with_valid_tls(self):
        with urllib.request.urlopen(self.https_url + "/", timeout=10) as response:
            self.assertEqual(response.status, 200)

    def test_customer_role_cannot_create_devices(self):
        if not self.customer_password:
            self.skipTest("Set TB_CUSTOMER_PASSWORD to verify Customer role restrictions.")

        login_req = urllib.request.Request(
            self.https_url + "/api/auth/login",
            data=json.dumps(
                {"username": self.customer_user, "password": self.customer_password}
            ).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(login_req, timeout=10) as response:
            token = json.loads(response.read().decode("utf-8"))["token"]

        create_req = urllib.request.Request(
            self.https_url + "/api/device",
            data=json.dumps({"name": "forbidden-device", "type": "default"}).encode("utf-8"),
            headers={
                "Content-Type": "application/json",
                "X-Authorization": f"Bearer {token}",
            },
            method="POST",
        )
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            urllib.request.urlopen(create_req, timeout=10)
        self.assertEqual(ctx.exception.code, 403)


if __name__ == "__main__":
    unittest.main()
