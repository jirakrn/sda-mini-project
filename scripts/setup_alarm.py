#!/usr/bin/env python3
"""Configure a ThingsBoard High Temperature alarm rule and optionally trigger it."""

import argparse
import json
import os
from pathlib import Path
import sys
import time
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from simulator.thingsboard import ensure_fleet, login, request_json

ALARM_RULE_ID = "sda-high-temp-alarm"
ALARM_TYPE = "High Temperature"


def build_alarm_rule(threshold: float = 35.0) -> dict[str, object]:
    """Build a ThingsBoard Device Profile alarm rule for temperature > threshold."""
    return {
        "id": ALARM_RULE_ID,
        "alarmType": ALARM_TYPE,
        "createRules": {
            "CRITICAL": {
                "condition": {
                    "condition": [
                        {
                            "key": {"type": "TIME_SERIES", "key": "temperature"},
                            "valueType": "NUMERIC",
                            "predicate": {
                                "type": "NUMERIC",
                                "operation": "GREATER",
                                "value": {"defaultValue": float(threshold)},
                            },
                        }
                    ],
                    "spec": {"type": "SIMPLE"},
                },
                "schedule": None,
                "alarmDetails": f"Temperature exceeded {threshold} C.",
            }
        },
        "clearRule": {
            "condition": {
                "condition": [
                    {
                        "key": {"type": "TIME_SERIES", "key": "temperature"},
                        "valueType": "NUMERIC",
                        "predicate": {
                            "type": "NUMERIC",
                            "operation": "LESS_OR_EQUAL",
                            "value": {"defaultValue": float(threshold)},
                        },
                    }
                ],
                "spec": {"type": "SIMPLE"},
            },
            "schedule": None,
            "alarmDetails": f"Temperature returned to {threshold} C or below.",
        },
        "propagate": False,
        "propagateToOwner": False,
        "propagateToTenant": False,
    }


def upsert_alarm_on_profile(
    profile: dict[str, object], threshold: float = 35.0
) -> dict[str, object]:
    """Return an updated Device Profile dict with the High Temperature alarm rule."""
    updated = json.loads(json.dumps(profile))
    profile_data = updated.setdefault("profileData", {})
    alarms = list(profile_data.get("alarms") or [])
    new_rule = build_alarm_rule(threshold=threshold)
    alarms = [
        rule
        for rule in alarms
        if rule.get("id") != ALARM_RULE_ID and rule.get("alarmType") != ALARM_TYPE
    ]
    alarms.append(new_rule)
    profile_data["alarms"] = alarms
    return updated


def find_device_profile(base_url: str, token: str, name: str) -> dict[str, object]:
    """Find a ThingsBoard Device Profile by exact name."""
    _, body = request_json(
        base_url,
        f"/api/deviceProfiles?pageSize=50&page=0&textSearch={name}",
        token=token,
    )
    if not isinstance(body, dict):
        raise RuntimeError("Unexpected response from /api/deviceProfiles.")
    for item in body.get("data", []):
        if isinstance(item, dict) and item.get("name") == name:
            return item
    raise RuntimeError(
        f"Device profile '{name}' not found. Run 'make simulate' once to create devices first."
    )


def post_device_telemetry(base_url: str, access_token: str, payload: dict[str, object]) -> int:
    """Publish a single telemetry sample via the ThingsBoard device HTTP API."""
    url = f"{base_url.rstrip('/')}/api/v1/{access_token}/telemetry"
    request = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=10) as response:
        return response.status


def active_alarms_for_device(base_url: str, token: str, device_id: str) -> list[dict[str, object]]:
    """Fetch active alarms for one device."""
    _, body = request_json(
        base_url,
        f"/api/alarm/DEVICE/{device_id}?pageSize=10&page=0&searchStatus=ACTIVE",
        token=token,
    )
    if not isinstance(body, dict):
        return []
    return list(body.get("data") or [])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--tb-url",
        default=os.environ.get("TB_BASE_URL") or "http://localhost:9090",
        help="ThingsBoard base URL.",
    )
    parser.add_argument(
        "--tb-user",
        default=os.environ.get("TB_TENANT_USER") or "tenant@thingsboard.org",
        help="ThingsBoard tenant username.",
    )
    parser.add_argument(
        "--tb-password",
        default=os.environ.get("TB_TENANT_PASSWORD") or "tenant",
        help="ThingsBoard tenant password.",
    )
    parser.add_argument(
        "--profile",
        default="iot-sensor",
        help="Device Profile name to attach the alarm rule to.",
    )
    parser.add_argument(
        "--threshold",
        type=float,
        default=35.0,
        help="Temperature threshold in Celsius that raises a CRITICAL alarm.",
    )
    parser.add_argument(
        "--trigger",
        action="store_true",
        help="Send a sample above threshold to iot-sensor-01 and verify an ACTIVE alarm.",
    )
    args = parser.parse_args()

    token = login(args.tb_url, args.tb_user, args.tb_password)
    fleet = ensure_fleet(args.tb_url, token, count=1, prefix="iot-sensor")
    profile = find_device_profile(args.tb_url, token, args.profile)
    updated = upsert_alarm_on_profile(profile, threshold=args.threshold)
    request_json(args.tb_url, "/api/deviceProfile", method="POST", payload=updated, token=token)
    print(f"Configured '{ALARM_TYPE}' (> {args.threshold} C) alarm rule on profile '{args.profile}'.")

    if not args.trigger:
        return 0

    device = fleet[0]
    probe_temp = round(args.threshold + 5.0, 2)
    post_device_telemetry(
        args.tb_url,
        device.access_token,
        {"temperature": probe_temp, "humidity": 55.0, "battery": 90.0},
    )
    print(f"Sent trigger sample temperature={probe_temp} C to {device.name}.")

    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        alarms = active_alarms_for_device(args.tb_url, token, device.device_id)
        matching = [a for a in alarms if a.get("type") == ALARM_TYPE]
        if matching:
            alarm = matching[0]
            print(
                f"Verified ACTIVE alarm: type={alarm.get('type')} "
                f"severity={alarm.get('severity')} status={alarm.get('status')}"
            )
            return 0
        time.sleep(1)

    raise RuntimeError(f"Expected ACTIVE '{ALARM_TYPE}' alarm for {device.name}, but none appeared.")


if __name__ == "__main__":
    raise SystemExit(main())
