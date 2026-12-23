"""Phase 3 checks for TLS proxy config, Terraform firewall rules, and multi-user access."""

import json
import os
import unittest
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent


def active_lines(path: Path) -> str:
    """Return non-empty, non-comment lines from a configuration file."""
    return "\n".join(
        line
        for line in path.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    )


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class SecurityConfigTest(unittest.TestCase):
    def test_nginx_template_enforces_tls_headers_and_limits(self):
        cfg = active_lines(ROOT / "proxy" / "nginx.conf.template")
        self.assertIn("return 301 https://${DOMAIN_NAME}$request_uri;", cfg)
        self.assertNotIn("listen [::]:", cfg)
        self.assertIn("ssl_protocols       TLSv1.2 TLSv1.3;", cfg)
        self.assertIn("ssl_session_tickets off;", cfg)
        self.assertNotIn("ssl_prefer_server_ciphers on;", cfg)
        self.assertIn("ssl_ciphers", cfg)
        self.assertIn("proxy_set_header X-Forwarded-For $remote_addr;", cfg)
        self.assertNotIn("$proxy_add_x_forwarded_for", cfg)
        self.assertIn("Strict-Transport-Security", cfg)
        self.assertIn("X-Content-Type-Options", cfg)
        self.assertIn("X-Frame-Options", cfg)
        self.assertIn("Content-Security-Policy", cfg)
        self.assertIn("listen 8883 ssl;", cfg)
        self.assertIn("shared:STREAM_SSL:10m;", cfg)
        self.assertIn("limit_conn mqtt_conn 100;", cfg)
        self.assertIn("location = /api/auth/login", cfg)
        self.assertIn("location ^~ /api/auth/2fa/", cfg)
        self.assertIn("location ^~ /api/auth/", cfg)
        self.assertIn("limit_req zone=login_limit", cfg)
        self.assertIn("limit_req zone=auth_api_limit", cfg)
        self.assertIn("server thingsboard:1883;", cfg)

    def test_cloud_compose_scopes_mounts_and_hides_plain_ports(self):
        cfg = active_lines(ROOT / "compose.cloud.yaml")
        self.assertIn('"127.0.0.1:8080:8080"', cfg)
        self.assertIn('"127.0.0.1:1883:1883"', cfg)
        self.assertIn('"80:80"', cfg)
        self.assertIn('"443:443"', cfg)
        self.assertIn('"8883:8883"', cfg)
        self.assertIn("/etc/letsencrypt/live/${DOMAIN_NAME}:/etc/letsencrypt/live/${DOMAIN_NAME}:ro", cfg)
        self.assertIn("/etc/letsencrypt/archive/${DOMAIN_NAME}:/etc/letsencrypt/archive/${DOMAIN_NAME}:ro", cfg)
        self.assertNotIn("- /etc/letsencrypt:/etc/letsencrypt:ro", cfg)

    def test_terraform_defaults_fail_closed_and_use_tls(self):
        main_tf = active_lines(ROOT / "terraform" / "main.tf")
        variables_tf = active_lines(ROOT / "terraform" / "variables.tf")
        self.assertIn('mqtt_ports       = var.enable_tls ? ["8883"] : ["1883", "8883"]', main_tf)
        self.assertIn('variable "enable_tls"', variables_tf)
        self.assertIn("default     = true", variables_tf)
        self.assertNotIn('default     = ["0.0.0.0/0"]', variables_tf)

    def test_deploy_script_configures_renewal_and_strict_domain_check(self):
        deploy = (ROOT / "scripts" / "deploy").read_text(encoding="utf-8")
        self.assertIn("/etc/cron.d/sda-certbot-renew", deploy)
        self.assertIn("certbot renew --webroot", deploy)
        self.assertIn("/var/log/sda-certbot-renew.log", deploy)
        self.assertIn('config --format json', deploy)
        self.assertIn("ALLOW_NO_TLS_EMAIL", deploy)
        self.assertIn("Docker Compose v2.24.0+", deploy)


@unittest.skipUnless(
    os.environ.get("TB_SECURITY_URL"),
    "Set TB_SECURITY_URL=https://<domain> to run live TLS and multi-user checks.",
)
class LiveSecurityTest(unittest.TestCase):
    def setUp(self):
        self.https_url = os.environ["TB_SECURITY_URL"].rstrip("/")
        self.http_url = self.https_url.replace("https://", "http://", 1)
        self.customer_user = os.environ.get("TB_CUSTOMER_USER", "")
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
        if not self.customer_user or not self.customer_password:
            self.skipTest(
                "Set TB_CUSTOMER_USER and TB_CUSTOMER_PASSWORD to verify Customer role restrictions."
            )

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
