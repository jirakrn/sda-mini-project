#!/usr/bin/env python3
"""Configure ThingsBoard multi-user customer isolation (RBAC) for IoT devices."""

import argparse
import os
from pathlib import Path
import sys
import urllib.error
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from simulator.thingsboard import (
    DeviceCredentials,
    ensure_dashboard,
    ensure_fleet,
    login,
    request_json,
)

NULL_UUID = "13814000-1dd2-11b2-8080-808080808080"
LOCAL_HOSTS = {"localhost", "127.0.0.1", "::1"}


def is_local_url(base_url: str) -> bool:
    """Return True when the ThingsBoard URL targets the local host."""
    hostname = (urllib.parse.urlparse(base_url).hostname or "").lower()
    return hostname in LOCAL_HOSTS


def resolve_customer_password(base_url: str, password: str | None) -> str:
    """Resolve the customer password, requiring an explicit value outside localhost."""
    if password and password.strip():
        return password.strip()
    if is_local_url(base_url):
        return "customer"
    raise ValueError(
        "Set TB_CUSTOMER_PASSWORD or pass --customer-password for non-local ThingsBoard URLs."
    )


def _request_text(base_url: str, path: str, token: str, timeout: float = 10.0) -> str:
    """Send an authenticated GET request and return the decoded text body."""
    url = base_url.rstrip("/") + path
    request = urllib.request.Request(
        url,
        headers={"X-Authorization": f"Bearer {token}"},
        method="GET",
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        text = response.read().decode("utf-8").strip()
    if len(text) >= 2 and text[0] == '"' and text[-1] == '"':
        text = text[1:-1]
    return text


def extract_activate_token(activation_link: str) -> str:
    """Extract the activateToken query parameter from a ThingsBoard activation URL."""
    parsed = urllib.parse.urlparse(activation_link)
    tokens = urllib.parse.parse_qs(parsed.query).get("activateToken", [])
    if not tokens or not tokens[0].strip():
        raise RuntimeError(f"Activation link did not contain activateToken: {activation_link}")
    return tokens[0].strip()


def ensure_customer(base_url: str, token: str, title: str, timeout: float = 10.0) -> dict[str, object]:
    """Get or create a ThingsBoard Customer by exact title."""
    query = urllib.parse.urlencode({"customerTitle": title})
    try:
        _, existing = request_json(
            base_url,
            f"/api/tenant/customers?{query}",
            token=token,
            timeout=timeout,
        )
        if isinstance(existing, dict) and "id" in existing:
            return existing
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        error.close()

    _, created = request_json(
        base_url,
        "/api/customer",
        method="POST",
        payload={"title": title},
        token=token,
        timeout=timeout,
    )
    if not isinstance(created, dict) or "id" not in created:
        raise RuntimeError(f"Failed to create customer '{title}'.")
    return created


def find_customer_user(
    base_url: str,
    token: str,
    customer_id: str,
    email: str,
    timeout: float = 10.0,
) -> dict[str, object] | None:
    """Find a user belonging to a ThingsBoard Customer by exact email."""
    query = urllib.parse.urlencode({"pageSize": 50, "page": 0, "textSearch": email})
    _, body = request_json(
        base_url,
        f"/api/customer/{customer_id}/users?{query}",
        token=token,
        timeout=timeout,
    )
    if not isinstance(body, dict):
        return None
    for user in body.get("data", []):
        if isinstance(user, dict) and str(user.get("email", "")).lower() == email.lower():
            return user
    return None


def _activate_user_with_password(
    base_url: str,
    admin_token: str,
    user_id: str,
    password: str,
    timeout: float = 10.0,
) -> None:
    """Activate a newly created ThingsBoard user and set their password."""
    link = _request_text(
        base_url,
        f"/api/user/{user_id}/activationLink",
        token=admin_token,
        timeout=timeout,
    )
    activate_token = extract_activate_token(link)
    request_json(
        base_url,
        "/api/noauth/activate?sendActivationMail=false",
        method="POST",
        payload={"activateToken": activate_token, "password": password},
        timeout=timeout,
    )


def ensure_customer_user(
    base_url: str,
    admin_token: str,
    customer_id: str,
    email: str,
    password: str,
    first_name: str = "Customer",
    last_name: str = "User",
    dashboard_id: str | None = None,
    timeout: float = 10.0,
) -> dict[str, object]:
    """Ensure a Customer User exists, is activated, and points to the assigned dashboard."""
    user = find_customer_user(base_url, admin_token, customer_id, email, timeout=timeout)
    created = False
    if user is None:
        additional_info: dict[str, object] = {}
        if dashboard_id:
            additional_info["defaultDashboardId"] = dashboard_id
            additional_info["defaultDashboardFullscreen"] = False
        payload: dict[str, object] = {
            "authority": "CUSTOMER_USER",
            "customerId": {"id": customer_id, "entityType": "CUSTOMER"},
            "email": email,
            "firstName": first_name,
            "lastName": last_name,
            "additionalInfo": additional_info,
        }
        _, saved = request_json(
            base_url,
            "/api/user?sendActivationMail=false",
            method="POST",
            payload=payload,
            token=admin_token,
            timeout=timeout,
        )
        if not isinstance(saved, dict) or "id" not in saved:
            raise RuntimeError(f"Failed to create customer user '{email}'.")
        user = saved
        created = True
    elif dashboard_id:
        info = dict(user.get("additionalInfo") or {})
        if info.get("defaultDashboardId") != dashboard_id:
            info["defaultDashboardId"] = dashboard_id
            info["defaultDashboardFullscreen"] = False
            updated_user = dict(user)
            updated_user["additionalInfo"] = info
            _, saved = request_json(
                base_url,
                "/api/user?sendActivationMail=false",
                method="POST",
                payload=updated_user,
                token=admin_token,
                timeout=timeout,
            )
            if isinstance(saved, dict):
                user = saved

    user_id = str(user["id"]["id"])
    if created:
        _activate_user_with_password(base_url, admin_token, user_id, password, timeout=timeout)
    else:
        try:
            login(base_url, email, password, timeout=timeout)
        except urllib.error.HTTPError as error:
            error.close()
            if error.code in (401, 403):
                try:
                    _activate_user_with_password(base_url, admin_token, user_id, password, timeout=timeout)
                except urllib.error.HTTPError:
                    raise RuntimeError(
                        f"Customer user '{email}' already exists with a different password. "
                        "Pass the matching TB_CUSTOMER_PASSWORD."
                    ) from error
            else:
                raise
    return user


def assign_device_to_customer(
    base_url: str,
    admin_token: str,
    customer_id: str,
    device_id: str,
    timeout: float = 10.0,
) -> None:
    """Assign a device to the specified ThingsBoard Customer."""
    request_json(
        base_url,
        f"/api/customer/{customer_id}/device/{device_id}",
        method="POST",
        token=admin_token,
        timeout=timeout,
    )


def unassign_device_from_customer(
    base_url: str,
    admin_token: str,
    device_id: str,
    timeout: float = 10.0,
) -> None:
    """Remove any customer assignment from a device so only the tenant admin sees it."""
    _, device = request_json(
        base_url,
        f"/api/device/{device_id}",
        token=admin_token,
        timeout=timeout,
    )
    if not isinstance(device, dict):
        return
    customer_ref = device.get("customerId")
    customer_id = customer_ref.get("id") if isinstance(customer_ref, dict) else None
    if customer_id and customer_id != NULL_UUID:
        request_json(
            base_url,
            f"/api/customer/device/{device_id}",
            method="DELETE",
            token=admin_token,
            timeout=timeout,
        )


def assign_dashboard_to_customer(
    base_url: str,
    admin_token: str,
    customer_id: str,
    dashboard_id: str,
    timeout: float = 10.0,
) -> None:
    """Assign a dashboard to the specified ThingsBoard Customer."""
    request_json(
        base_url,
        f"/api/customer/{customer_id}/dashboard/{dashboard_id}",
        method="POST",
        token=admin_token,
        timeout=timeout,
    )


def verify_isolation(
    base_url: str,
    admin_token: str,
    customer_id: str,
    customer_email: str,
    customer_password: str,
    assigned_devices: list[DeviceCredentials],
    admin_only_devices: list[DeviceCredentials],
    dashboard_id: str | None = None,
    device_type: str = "iot-sensor",
    timeout: float = 10.0,
) -> tuple[list[str], list[str]]:
    """Verify Admin sees all devices while Customer User sees only assigned devices."""
    query = urllib.parse.urlencode({"pageSize": 50, "page": 0, "type": device_type})
    _, admin_body = request_json(
        base_url,
        f"/api/tenant/devices?{query}",
        token=admin_token,
        timeout=timeout,
    )
    admin_names = sorted(
        str(item["name"])
        for item in (admin_body.get("data", []) if isinstance(admin_body, dict) else [])
        if isinstance(item, dict) and item.get("name")
    )

    user_token = login(base_url, customer_email, customer_password, timeout=timeout)
    _, customer_body = request_json(
        base_url,
        f"/api/customer/{customer_id}/devices?pageSize=50&page=0",
        token=user_token,
        timeout=timeout,
    )
    customer_names = sorted(
        str(item["name"])
        for item in (customer_body.get("data", []) if isinstance(customer_body, dict) else [])
        if isinstance(item, dict) and item.get("name")
    )

    expected_assigned = sorted(device.name for device in assigned_devices)
    if customer_names != expected_assigned:
        raise RuntimeError(
            f"Expected customer '{customer_email}' to see {expected_assigned}, "
            f"but got {customer_names}."
        )

    if dashboard_id:
        request_json(
            base_url,
            f"/api/dashboard/{dashboard_id}",
            token=user_token,
            timeout=timeout,
        )

    for device in admin_only_devices:
        if device.name not in admin_names:
            raise RuntimeError(f"Admin device list is missing '{device.name}'.")
        try:
            request_json(
                base_url,
                f"/api/device/{device.device_id}",
                token=user_token,
                timeout=timeout,
            )
        except urllib.error.HTTPError as error:
            error.close()
            if error.code not in (403, 404):
                raise RuntimeError(
                    f"Expected HTTP 403/404 when customer accesses '{device.name}', got {error.code}."
                ) from error
        else:
            raise RuntimeError(
                f"Security failure: customer '{customer_email}' was able to read '{device.name}'."
            )

    return admin_names, customer_names


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--tb-url",
        default=os.environ.get("TB_BASE_URL") or "http://localhost:9090",
        help="ThingsBoard base URL.",
    )
    parser.add_argument(
        "--tb-user",
        default=os.environ.get("TB_TENANT_USER") or "tenant@thingsboard.org",
        help="ThingsBoard tenant administrator username.",
    )
    parser.add_argument(
        "--tb-password",
        default=os.environ.get("TB_TENANT_PASSWORD") or "tenant",
        help="ThingsBoard tenant administrator password.",
    )
    parser.add_argument(
        "--customer-title",
        default=os.environ.get("TB_CUSTOMER_TITLE") or "SDA Customer 1",
        help="Name of the ThingsBoard Customer to create or update.",
    )
    parser.add_argument(
        "--customer-email",
        default=os.environ.get("TB_CUSTOMER_USER") or "user1@sda.local",
        help="Login email for the Customer User.",
    )
    parser.add_argument(
        "--customer-password",
        default=os.environ.get("TB_CUSTOMER_PASSWORD") or "",
        help="Login password for the Customer User (required for non-local URLs).",
    )
    parser.add_argument(
        "--devices",
        type=int,
        default=int(os.environ.get("CUSTOMER_DEMO_DEVICES", "2")),
        help="Minimum number of iot-sensor devices to ensure (must be >= 2).",
    )
    parser.add_argument(
        "--assign-count",
        type=int,
        default=int(os.environ.get("CUSTOMER_ASSIGN_COUNT", "1")),
        help="Number of devices assigned to the customer (must be < --devices).",
    )
    parser.add_argument(
        "--dashboard-title",
        default=os.environ.get("SIMULATOR_DASHBOARD_TITLE") or "IoT Sensor Fleet",
        help="Dashboard title to create/update and assign to the customer.",
    )
    parser.add_argument(
        "--skip-verify",
        action="store_true",
        help="Skip the post-setup RBAC verification queries.",
    )
    args = parser.parse_args(argv)

    if args.devices < 2:
        raise SystemExit("--devices must be at least 2 to demonstrate isolation.")
    if args.assign_count < 1 or args.assign_count >= args.devices:
        raise SystemExit("--assign-count must be at least 1 and less than --devices.")

    customer_password = resolve_customer_password(args.tb_url, args.customer_password)

    admin_token = login(args.tb_url, args.tb_user, args.tb_password)
    fleet = ensure_fleet(args.tb_url, admin_token, count=args.devices, prefix="iot-sensor")
    dashboard = ensure_dashboard(
        args.tb_url,
        admin_token,
        title=args.dashboard_title,
        devices=fleet,
    )
    dashboard_id = str(dashboard["id"]["id"])

    customer = ensure_customer(args.tb_url, admin_token, args.customer_title)
    customer_id = str(customer["id"]["id"])

    assigned = fleet[: args.assign_count]
    admin_only = fleet[args.assign_count :]

    for device in assigned:
        assign_device_to_customer(args.tb_url, admin_token, customer_id, device.device_id)
    for device in admin_only:
        unassign_device_from_customer(args.tb_url, admin_token, device.device_id)

    assign_dashboard_to_customer(args.tb_url, admin_token, customer_id, dashboard_id)
    ensure_customer_user(
        args.tb_url,
        admin_token,
        customer_id=customer_id,
        email=args.customer_email,
        password=customer_password,
        dashboard_id=dashboard_id,
    )

    print(
        f"Configured customer '{args.customer_title}' (user: {args.customer_email}) "
        f"with assigned devices {[d.name for d in assigned]}."
    )
    print(f"Admin-only devices: {[d.name for d in admin_only]}")
    print(f"Assigned dashboard: {args.tb_url.rstrip('/')}/dashboards/{dashboard_id}")

    if not args.skip_verify:
        admin_names, customer_names = verify_isolation(
            args.tb_url,
            admin_token,
            customer_id=customer_id,
            customer_email=args.customer_email,
            customer_password=customer_password,
            assigned_devices=assigned,
            admin_only_devices=admin_only,
            dashboard_id=dashboard_id,
        )
        print(f"Verified Admin ({args.tb_user}) sees {len(admin_names)} device(s): {admin_names}")
        print(
            f"Verified Customer ({args.customer_email}) sees {len(customer_names)} device(s): "
            f"{customer_names} (HTTP 403 on admin-only devices)"
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
