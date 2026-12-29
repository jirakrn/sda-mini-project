#!/usr/bin/env python3
"""Provision IoT simulator devices and sync their ThingsBoard tokens to Secret Manager."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from simulator.thingsboard import DeviceCredentials, ensure_fleet, login


def build_token_map(devices: list[DeviceCredentials | dict[str, str]]) -> dict[str, str]:
    """Build a deterministic map of device name to ThingsBoard access token."""
    token_map: dict[str, str] = {}
    for device in devices:
        if isinstance(device, DeviceCredentials):
            name = device.name.strip()
            token = device.access_token.strip()
        else:
            name = str(device.get("name", "")).strip()
            token = str(device.get("access_token", "")).strip()
        if not name or not token:
            raise ValueError(f"Invalid device record: {device!r}")
        token_map[name] = token
    return dict(sorted(token_map.items()))


def push_tokens_to_secret_manager(
    project_id: str,
    secret_id: str,
    token_map: dict[str, str],
    *,
    runner=subprocess.run,
) -> None:
    """Write the JSON token map as a new Secret Manager version via stdin."""
    payload = json.dumps(token_map, sort_keys=True)
    runner(
        [
            "gcloud",
            "secrets",
            "versions",
            "add",
            secret_id,
            f"--project={project_id}",
            "--data-file=-",
        ],
        input=payload,
        text=True,
        capture_output=True,
        check=True,
        timeout=30,
    )


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Provision N simulator devices and sync access tokens to Google Secret Manager."
    )
    parser.add_argument(
        "--tb-url",
        default=os.environ.get("TB_BASE_URL", "http://localhost:9090"),
        help="ThingsBoard base URL (default: TB_BASE_URL or http://localhost:9090).",
    )
    parser.add_argument(
        "--tb-user",
        default=os.environ.get("TB_USERNAME", "tenant@thingsboard.org"),
        help="ThingsBoard tenant administrator email.",
    )
    parser.add_argument(
        "--tb-password",
        default=os.environ.get("TB_PASSWORD", "tenant"),
        help="ThingsBoard tenant administrator password.",
    )
    parser.add_argument(
        "--devices",
        type=int,
        default=int(os.environ.get("SIMULATOR_DEVICES", "20")),
        help="Number of simulator devices to provision (default: 20).",
    )
    parser.add_argument(
        "--prefix",
        default="iot-sensor",
        help="Device name prefix (default: iot-sensor).",
    )
    parser.add_argument(
        "--project-id",
        default=os.environ.get("GCP_PROJECT_ID", ""),
        help="Google Cloud project ID for Secret Manager sync.",
    )
    parser.add_argument(
        "--secret-id",
        default=os.environ.get("TB_TOKENS_SECRET_ID", "sda-iot-device-tokens"),
        help="Google Secret Manager secret ID (default: sda-iot-device-tokens).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Provision devices and report count without writing to Secret Manager.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if args.devices < 1:
        raise SystemExit("--devices must be at least 1.")

    jwt_token = login(args.tb_url, args.tb_user, args.tb_password)
    fleet = ensure_fleet(args.tb_url, jwt_token, args.devices, prefix=args.prefix)
    token_map = build_token_map(fleet)

    print(f"Provisioned {len(token_map)} device(s): {min(token_map)} .. {max(token_map)}")
    if args.dry_run:
        print("Dry-run mode: skipped Secret Manager update.")
        return 0

    if not args.project_id.strip():
        raise SystemExit("Set --project-id or GCP_PROJECT_ID to update Secret Manager (or use --dry-run).")

    push_tokens_to_secret_manager(args.project_id.strip(), args.secret_id, token_map)
    print(
        f"Updated Secret Manager secret '{args.secret_id}' in project '{args.project_id.strip()}' "
        f"with {len(token_map)} device token(s)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
