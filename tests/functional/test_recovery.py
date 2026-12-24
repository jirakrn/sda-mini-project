"""Phase 4 checks for backup/snapshot config, alarm rules, and optional Docker recovery."""

import os
import subprocess
import time
import unittest
import uuid
from pathlib import Path

from scripts.setup_alarm import (
    ALARM_RULE_ID,
    ALARM_TYPE,
    build_alarm_rule,
    build_rule_chain_metadata,
    upsert_alarm_on_profile,
)

ROOT = Path(__file__).resolve().parent.parent.parent


def active_lines(path: Path) -> str:
    """Return non-empty, non-comment lines from a configuration file."""
    return "\n".join(
        line
        for line in path.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    )


class RecoveryConfigTest(unittest.TestCase):
    def test_terraform_recovery_enforces_private_bucket_and_snapshot_policy(self):
        cfg = active_lines(ROOT / "terraform" / "recovery.tf")
        self.assertIn('resource "google_storage_bucket" "backups"', cfg)
        self.assertIn("uniform_bucket_level_access = true", cfg)
        self.assertIn('public_access_prevention    = "enforced"', cfg)
        self.assertIn("age = 7", cfg)
        self.assertIn('role   = "roles/storage.objectCreator"', cfg)
        self.assertIn('role   = "roles/storage.objectViewer"', cfg)
        self.assertIn('resource "google_compute_resource_policy" "vm_snapshot_schedule"', cfg)
        self.assertIn("max_retention_days    = 3", cfg)
        self.assertIn('on_source_disk_delete = "APPLY_RETENTION_POLICY"', cfg)
        self.assertIn(
            'resource "google_compute_disk_resource_policy_attachment" "vm_boot_disk"',
            cfg,
        )

    def test_backup_and_restore_scripts_pass_syntax_and_safety_checks(self):
        backup = ROOT / "scripts" / "backup"
        restore = ROOT / "scripts" / "restore"
        for script in (backup, restore):
            result = subprocess.run(
                ["bash", "-n", str(script)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, f"bash -n failed for {script}: {result.stderr}")

        backup_text = backup.read_text(encoding="utf-8")
        self.assertIn("pg_dump -U postgres -d thingsboard", backup_text)
        self.assertIn("gzip -t", backup_text)
        self.assertIn("umask 077", backup_text)

        restore_text = restore.read_text(encoding="utf-8")
        self.assertIn("gzip -t", restore_text)
        self.assertIn("ON_ERROR_STOP=1", restore_text)


class AlarmRuleTest(unittest.TestCase):
    def test_build_alarm_rule_sets_critical_and_clear_thresholds(self):
        rule = build_alarm_rule(threshold=37.5)
        self.assertEqual(rule["id"], ALARM_RULE_ID)
        self.assertEqual(rule["alarmType"], ALARM_TYPE)
        create_pred = rule["createRules"]["CRITICAL"]["condition"]["condition"][0]["predicate"]
        clear_pred = rule["clearRule"]["condition"]["condition"][0]["predicate"]
        self.assertEqual(create_pred["operation"], "GREATER")
        self.assertEqual(create_pred["value"]["defaultValue"], 37.5)
        self.assertEqual(clear_pred["operation"], "LESS_OR_EQUAL")
        self.assertEqual(clear_pred["value"]["defaultValue"], 37.5)

    def test_rule_chain_metadata_routes_device_profile_node_to_timeseries(self):
        rc_id = {"entityType": "RULE_CHAIN", "id": "rc-001"}
        meta = build_rule_chain_metadata(rc_id)
        self.assertEqual(meta["firstNodeIndex"], 0)
        types = [n["type"] for n in meta["nodes"]]
        self.assertEqual(
            types,
            [
                "org.thingsboard.rule.engine.profile.TbDeviceProfileNode",
                "org.thingsboard.rule.engine.filter.TbMsgTypeSwitchNode",
                "org.thingsboard.rule.engine.telemetry.TbMsgTimeseriesNode",
            ],
        )
        self.assertEqual(
            meta["connections"],
            [
                {"fromIndex": 0, "toIndex": 1, "type": "Success"},
                {"fromIndex": 1, "toIndex": 2, "type": "Post telemetry"},
            ],
        )

    def test_upsert_alarm_on_profile_is_idempotent_and_preserves_other_alarms(self):
        profile = {
            "name": "iot-sensor",
            "profileData": {
                "alarms": [{"id": "existing-rule", "alarmType": "Low Battery"}],
            },
        }
        rc_id = {"entityType": "RULE_CHAIN", "id": "rc-001"}
        once = upsert_alarm_on_profile(profile, threshold=35.0, rule_chain_id=rc_id)
        twice = upsert_alarm_on_profile(once, threshold=36.0, rule_chain_id=rc_id)
        self.assertEqual(twice["defaultRuleChainId"], rc_id)
        alarms = twice["profileData"]["alarms"]
        self.assertEqual(len(alarms), 2)
        self.assertEqual(alarms[0]["id"], "existing-rule")
        self.assertEqual(alarms[1]["id"], ALARM_RULE_ID)
        self.assertEqual(
            alarms[1]["createRules"]["CRITICAL"]["condition"]["condition"][0]["predicate"]["value"][
                "defaultValue"
            ],
            36.0,
        )


@unittest.skipUnless(
    os.environ.get("RUN_DOCKER_RECOVERY_TEST") == "1",
    "Set RUN_DOCKER_RECOVERY_TEST=1 on a Docker host to run live Postgres backup/restore and crash-restart tests.",
)
class LocalDockerRecoveryTest(unittest.TestCase):
    def test_postgres_dump_restore_and_restart_policy(self):
        name = f"sda-recovery-test-{uuid.uuid4().hex[:8]}"
        marker = f"probe-{uuid.uuid4().hex}"
        dump_path = ROOT / "backups" / f"{name}.sql.gz"
        dump_path.parent.mkdir(parents=True, exist_ok=True)

        def cleanup():
            subprocess.run(["docker", "rm", "-f", name], check=False, capture_output=True)
            dump_path.unlink(missing_ok=True)

        self.addCleanup(cleanup)

        subprocess.run(
            [
                "docker",
                "run",
                "-d",
                "--name",
                name,
                "--restart",
                "unless-stopped",
                "-e",
                "POSTGRES_DB=thingsboard",
                "-e",
                "POSTGRES_USER=postgres",
                "-e",
                "POSTGRES_PASSWORD=postgres",
                "postgres:16",
            ],
            check=True,
            capture_output=True,
        )

        # Wait until Postgres is ready.
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            ready = subprocess.run(
                ["docker", "exec", name, "pg_isready", "-U", "postgres", "-d", "thingsboard"],
                capture_output=True,
                check=False,
            )
            if ready.returncode == 0:
                break
            time.sleep(1)
        else:
            self.fail("Temporary Postgres container did not become ready.")

        # Insert unique marker, dump compressed SQL, drop table, restore, and verify marker.
        subprocess.run(
            [
                "docker",
                "exec",
                name,
                "psql",
                "-v",
                "ON_ERROR_STOP=1",
                "-U",
                "postgres",
                "-d",
                "thingsboard",
                "-c",
                f"CREATE TABLE recovery_probe (val text); INSERT INTO recovery_probe VALUES ('{marker}');",
            ],
            check=True,
            capture_output=True,
        )

        dump = subprocess.run(
            [
                "bash",
                "-euo",
                "pipefail",
                "-c",
                f"docker exec '{name}' pg_dump -U postgres -d thingsboard --clean --if-exists | gzip -c > '{dump_path}'",
            ],
            check=True,
            capture_output=True,
            text=True,
        )
        self.assertEqual(dump.returncode, 0)
        subprocess.run(["gzip", "-t", str(dump_path)], check=True)

        subprocess.run(
            [
                "docker",
                "exec",
                name,
                "psql",
                "-v",
                "ON_ERROR_STOP=1",
                "-U",
                "postgres",
                "-d",
                "thingsboard",
                "-c",
                "DROP TABLE recovery_probe;",
            ],
            check=True,
            capture_output=True,
        )

        subprocess.run(
            [
                "bash",
                "-euo",
                "pipefail",
                "-c",
                f"gzip -dc '{dump_path}' | docker exec -i '{name}' psql -v ON_ERROR_STOP=1 -U postgres -d thingsboard >/dev/null",
            ],
            check=True,
            capture_output=True,
            text=True,
        )

        restored = subprocess.run(
            [
                "docker",
                "exec",
                name,
                "psql",
                "-U",
                "postgres",
                "-d",
                "thingsboard",
                "-tAc",
                "SELECT val FROM recovery_probe;",
            ],
            check=True,
            capture_output=True,
            text=True,
        )
        self.assertEqual(restored.stdout.strip(), marker)

        # Simulate an unexpected in-container process crash (not manual `docker kill`,
        # which Docker treats as an intentional stop under `unless-stopped`).
        subprocess.run(["docker", "exec", name, "kill", "-QUIT", "1"], check=False, capture_output=True)
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            restarts = subprocess.run(
                ["docker", "inspect", "-f", "{{.RestartCount}}", name],
                capture_output=True,
                text=True,
                check=False,
            )
            ready = subprocess.run(
                ["docker", "exec", name, "pg_isready", "-U", "postgres", "-d", "thingsboard"],
                capture_output=True,
                check=False,
            )
            if ready.returncode == 0 and restarts.returncode == 0 and int(restarts.stdout.strip() or "0") >= 1:
                after_crash = subprocess.run(
                    [
                        "docker",
                        "exec",
                        name,
                        "psql",
                        "-U",
                        "postgres",
                        "-d",
                        "thingsboard",
                        "-tAc",
                        "SELECT val FROM recovery_probe;",
                    ],
                    check=True,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(after_crash.stdout.strip(), marker)
                return
            time.sleep(1)
        self.fail("Container did not recover automatically after in-container SIGQUIT crash.")


if __name__ == "__main__":
    unittest.main()
