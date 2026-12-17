#!/usr/bin/env python3
"""Write local Terraform firewall ranges for restricted or presentation access."""

import argparse
import ipaddress
import json
from pathlib import Path
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "terraform" / "access.auto.tfvars.json"


def current_ipv4() -> str:
    with urlopen("https://api.ipify.org", timeout=10) as response:
        address = ipaddress.ip_address(response.read().decode().strip())
    if address.version != 4:
        raise ValueError("The IP lookup service did not return an IPv4 address.")
    return f"{address}/32"


def access_ranges(mode: str, source: str) -> dict[str, list[str]]:
    return {
        "web_source_ranges": ["0.0.0.0/0"] if mode == "presentation" else [source],
        "mqtt_source_ranges": [source],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "mode", choices=("restricted", "presentation"), nargs="?", default="restricted"
    )
    mode = parser.parse_args().mode

    try:
        source = current_ipv4()
    except Exception as error:
        parser.error(f"Could not determine the current public IPv4 address: {error}")

    settings = access_ranges(mode, source)
    OUTPUT.write_text(json.dumps(settings, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {mode} firewall access settings to {OUTPUT.relative_to(ROOT)}")
    if mode == "presentation":
        print("Web access is public. MQTT remains limited to this IP address.")
    else:
        print(f"Web and MQTT access are limited to {source}.")


if __name__ == "__main__":
    main()
