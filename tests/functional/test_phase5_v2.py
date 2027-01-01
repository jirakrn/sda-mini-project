"""Unit and configuration checks for Phase 5 (Option B) K8s, Client VM #2, and Hybrid LB."""

import json
import subprocess
import unittest
from pathlib import Path
from unittest import mock

from scripts.sync_device_tokens import build_token_map, push_tokens_to_secret_manager

REPO_ROOT = Path(__file__).resolve().parents[2]


class DeviceTokenSyncTest(unittest.TestCase):
    def test_build_token_map_sorts_and_validates(self):
        devices = [
            {"name": "iot-sensor-02", "access_token": "tok-02"},
            {"name": "iot-sensor-01", "access_token": "tok-01"},
        ]
        result = build_token_map(devices)
        self.assertEqual(list(result.keys()), ["iot-sensor-01", "iot-sensor-02"])
        self.assertEqual(result["iot-sensor-01"], "tok-01")

        with self.assertRaises(ValueError):
            build_token_map([{"name": "iot-sensor-01", "access_token": ""}])

    def test_push_tokens_passes_json_via_stdin_not_cli_args(self):
        captured = {}

        def fake_run(cmd, **kwargs):
            captured["cmd"] = cmd
            captured["input"] = kwargs.get("input")
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

        push_tokens_to_secret_manager(
            "sda-proj",
            "sda-iot-device-tokens",
            {"iot-sensor-01": "secret-tok-1"},
            runner=fake_run,
        )
        self.assertIn("--data-file=-", captured["cmd"])
        self.assertNotIn("secret-tok-1", " ".join(captured["cmd"]))
        self.assertEqual(json.loads(captured["input"]), {"iot-sensor-01": "secret-tok-1"})


class Phase5ConfigTest(unittest.TestCase):
    def test_edge_dockerfile_uses_non_root_user_and_pinned_paho(self):
        dockerfile = (REPO_ROOT / "edge/Dockerfile").read_text(encoding="utf-8")
        self.assertIn("FROM python:3.13-slim", dockerfile)
        self.assertIn("paho-mqtt==2.1.0", dockerfile)
        self.assertIn("USER edgeuser", dockerfile)
        self.assertIn("scripts/edge_bridge.py", dockerfile)

    def test_k8s_manifests_define_option_b_microservices_hpa_and_routing(self):
        k8s_dir = REPO_ROOT / "k8s"
        expected_files = [
            "00-namespace-config.yaml",
            "01-thirdparty.yaml",
            "02-tb-db-setup-job.yaml",
            "03-tb-node.yaml",
            "04-tb-microservices.yaml",
            "05-hpa.yaml",
            "06-ingress-lb.yaml",
        ]
        combined = ""
        for name in expected_files:
            path = k8s_dir / name
            self.assertTrue(path.is_file(), f"Missing Kubernetes manifest: {name}")
            content = path.read_text(encoding="utf-8")
            self.assertNotIn("POSTGRES_PASSWORD: \"postgres\"", content)
            combined += "\n" + content

        # Microservices queue/cache/discovery settings.
        self.assertIn('TB_QUEUE_TYPE: "kafka"', combined)
        self.assertIn('CACHE_TYPE: "redis"', combined)
        self.assertIn('ZOOKEEPER_ENABLED: "true"', combined)
        self.assertIn("secretKeyRef:", combined)

        # Pinned 4.3.1.9 ThingsBoard CE microservice images.
        for image in (
            "thingsboard/tb-node:4.3.1.9",
            "thingsboard/tb-http-transport:4.3.1.9",
            "thingsboard/tb-mqtt-transport:4.3.1.9",
            "thingsboard/tb-web-ui:4.3.1.9",
            "thingsboard/tb-js-executor:4.3.1.9",
        ):
            self.assertIn(image, combined)

        # HPA configuration for HTTP transport and companion microservices.
        hpa = (k8s_dir / "05-hpa.yaml").read_text(encoding="utf-8")
        self.assertIn("apiVersion: autoscaling/v2", hpa)
        self.assertIn("name: tb-http-transport", hpa)
        self.assertIn("minReplicas: 2", hpa)
        self.assertIn("maxReplicas: 6", hpa)
        self.assertIn("averageUtilization: 60", hpa)

        # Layer-2 router directs /api/v1/ telemetry to HPA-scaled tb-http-transport.
        router = (k8s_dir / "06-ingress-lb.yaml").read_text(encoding="utf-8")
        self.assertIn("location ^~ /api/v1/", router)
        self.assertIn("proxy_pass http://tb-http-transport:8081;", router)
        self.assertIn("proxy_pass http://tb-node:8080;", router)
        self.assertIn("proxy_pass http://tb-web-ui:8080;", router)
        self.assertIn("type: LoadBalancer", router)

    def test_k8s_deploy_script_syntax_and_secret_safety(self):
        script = REPO_ROOT / "scripts/k8s_deploy.sh"
        content = script.read_text(encoding="utf-8")
        self.assertIn("--from-file=", content)
        self.assertNotIn("--from-literal=", content)
        result = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_terraform_v2_is_isolated_least_privilege_and_hardened(self):
        tf_main = (REPO_ROOT / "terraform-v2/main.tf").read_text(encoding="utf-8")
        # Uses read-only data sources for Phase 1-4 network/PubSub.
        self.assertIn('data "google_compute_network" "existing_vpc"', tf_main)
        self.assertIn('data "google_pubsub_topic" "existing_telemetry"', tf_main)
        # GKE zonal cluster with autoscaling and shielded nodes.
        self.assertIn('resource "google_container_cluster" "primary"', tf_main)
        self.assertIn("autoscaling {", tf_main)
        self.assertIn("enable_secure_boot          = true", tf_main)
        # Client VM #2 uses IAP-only SSH and publisher-only IAM.
        self.assertIn('source_ranges = ["35.235.240.0/20"]', tf_main)
        self.assertIn('role    = "roles/pubsub.publisher"', tf_main)
        self.assertIn('enable-oslogin     = "TRUE"', tf_main)
        self.assertNotIn("0.0.0.0/0", tf_main)

    def test_hybrid_lb_template_balances_gcp_k8s_and_proxmox_with_failover(self):
        lb = (REPO_ROOT / "proxy/nginx-hybrid-lb.conf.template").read_text(encoding="utf-8")
        self.assertIn("server ${PRIMARY_K8S_UPSTREAM} weight=4 max_fails=3 fail_timeout=15s;", lb)
        self.assertIn("server ${SECONDARY_PROXMOX_UPSTREAM} weight=1 max_fails=3 fail_timeout=15s;", lb)
        self.assertIn("proxy_next_upstream error timeout http_502 http_503 http_504;", lb)
        self.assertIn("ssl_protocols       TLSv1.2 TLSv1.3;", lb)
        self.assertIn("proxy_set_header X-Forwarded-For $remote_addr;", lb)
        self.assertIn("Strict-Transport-Security", lb)
        self.assertIn("server ${PRIMARY_K8S_MQTT_UPSTREAM} weight=4", lb)
        self.assertIn("server ${SECONDARY_PROXMOX_MQTT_UPSTREAM} weight=1", lb)

    def test_terraform_v2_monitoring_defines_dashboard_uptime_and_alerts(self):
        tf_mon = (REPO_ROOT / "terraform-v2/monitoring.tf").read_text(encoding="utf-8")
        self.assertIn('resource "google_monitoring_dashboard" "sda_v2"', tf_mon)
        self.assertIn('resource "google_monitoring_uptime_check_config" "gke_lb_health"', tf_mon)
        self.assertIn('resource "google_monitoring_alert_policy" "gke_lb_uptime"', tf_mon)
        self.assertIn('resource "google_monitoring_alert_policy" "gke_node_high_cpu"', tf_mon)
        self.assertIn('resource "google_monitoring_alert_policy" "pubsub_backlog"', tf_mon)
        self.assertIn('path         = "/healthz"', tf_mon)
        self.assertIn("legendTemplate", tf_mon)

    def test_v2_pubsub_demo_script_syntax(self):
        script = REPO_ROOT / "scripts/run_v2_pubsub_demo.sh"
        content = script.read_text(encoding="utf-8")
        self.assertIn("sync_device_tokens.py", content)
        self.assertIn("restore)", content)
        result = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_configure_hybrid_lb_script_syntax_and_failover_backup(self):
        script = REPO_ROOT / "scripts/configure_hybrid_lb.sh"
        content = script.read_text(encoding="utf-8")
        self.assertIn("nginx-hybrid-lb.conf.template", content)
        self.assertIn("server thingsboard:8080 max_fails=3 fail_timeout=15s backup;", content)
        self.assertIn("restore)", content)
        result = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
