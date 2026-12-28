"""ThingsBoard REST API helpers for device and dashboard provisioning."""

from dataclasses import dataclass
import json
import urllib.error
import urllib.parse
import urllib.request
import uuid


@dataclass(frozen=True)
class DeviceCredentials:
    """Identify one ThingsBoard device and its MQTT access token."""

    device_id: str
    name: str
    access_token: str


def request_json(
    base_url: str,
    path: str,
    method: str = "GET",
    payload: dict[str, object] | None = None,
    token: str | None = None,
    timeout: float = 10.0,
) -> tuple[int, dict[str, object] | list[object] | None]:
    """Send an HTTP JSON request to the ThingsBoard REST API."""
    url = base_url.rstrip("/") + path
    headers: dict[str, str] = {}
    data: bytes | None = None
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["X-Authorization"] = f"Bearer {token}"

    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(request, timeout=timeout) as response:
        body = response.read()
        return response.status, json.loads(body) if body else None


def login(base_url: str, username: str, password: str, timeout: float = 10.0) -> str:
    """Authenticate a ThingsBoard user and return a bearer JWT token."""
    _, body = request_json(
        base_url,
        "/api/auth/login",
        method="POST",
        payload={"username": username, "password": password},
        timeout=timeout,
    )
    if not isinstance(body, dict) or not body.get("token"):
        raise RuntimeError("ThingsBoard login response did not include an auth token.")
    return str(body["token"])


def find_device_by_name(
    base_url: str,
    token: str,
    name: str,
    timeout: float = 10.0,
) -> dict[str, object] | None:
    """Return an existing tenant device by exact name, or None when absent."""
    query = urllib.parse.urlencode({"deviceName": name})
    try:
        _, body = request_json(
            base_url,
            f"/api/tenant/devices?{query}",
            token=token,
            timeout=timeout,
        )
    except urllib.error.HTTPError as error:
        if error.code == 404:
            error.close()
            return None
        raise
    return body if isinstance(body, dict) else None


def ensure_device(
    base_url: str,
    token: str,
    name: str,
    device_type: str = "iot-sensor",
    timeout: float = 10.0,
) -> DeviceCredentials:
    """Get or create a ThingsBoard device and return its MQTT access token."""
    device = find_device_by_name(base_url, token, name, timeout=timeout)
    if device is None:
        _, created = request_json(
            base_url,
            "/api/device",
            method="POST",
            payload={"name": name, "type": device_type},
            token=token,
            timeout=timeout,
        )
        if not isinstance(created, dict):
            raise RuntimeError(f"Failed to create ThingsBoard device '{name}'.")
        device = created

    device_id = str(device["id"]["id"])
    _, credentials = request_json(
        base_url,
        f"/api/device/{device_id}/credentials",
        token=token,
        timeout=timeout,
    )
    if not isinstance(credentials, dict) or not credentials.get("credentialsId"):
        raise RuntimeError(f"Missing MQTT credentials for device '{name}'.")

    return DeviceCredentials(
        device_id=device_id,
        name=name,
        access_token=str(credentials["credentialsId"]),
    )


DEFAULT_DEVICE_LOCATIONS = (
    ("Lab-Room-101", "Customer-A"),
    ("Server-Room-202", "Admin-Core"),
    ("Edge-Gateway-303", "Admin-Edge"),
)
DEFAULT_DEVICE_MODEL = "ESP32-EnvSensor-v2"
DEFAULT_DEVICE_FIRMWARE = "1.4.2"


def default_device_attributes(index: int) -> dict[str, str]:
    """Build default server attributes for a numbered simulated sensor."""
    if 1 <= index <= len(DEFAULT_DEVICE_LOCATIONS):
        location, zone = DEFAULT_DEVICE_LOCATIONS[index - 1]
    else:
        location = f"Zone-Room-{100 + index}"
        zone = "Fleet"
    return {
        "location": location,
        "zone": zone,
        "model": DEFAULT_DEVICE_MODEL,
        "firmware": DEFAULT_DEVICE_FIRMWARE,
    }


def set_device_server_attributes(
    base_url: str,
    token: str,
    device_id: str,
    attributes: dict[str, object],
    timeout: float = 10.0,
) -> None:
    """Save server-scope metadata attributes for a ThingsBoard device."""
    request_json(
        base_url,
        f"/api/plugins/telemetry/DEVICE/{device_id}/SERVER_SCOPE",
        method="POST",
        payload=attributes,
        token=token,
        timeout=timeout,
    )


def ensure_fleet(
    base_url: str,
    token: str,
    count: int,
    prefix: str = "iot-sensor",
    device_type: str = "iot-sensor",
    timeout: float = 10.0,
) -> list[DeviceCredentials]:
    """Ensure a numbered fleet of ThingsBoard devices and metadata exists."""
    if count < 1:
        raise ValueError("Device count must be at least 1.")
    devices: list[DeviceCredentials] = []
    for index in range(1, count + 1):
        name = f"{prefix}-{index:02d}"
        creds = ensure_device(
            base_url,
            token,
            name=name,
            device_type=device_type,
            timeout=timeout,
        )
        set_device_server_attributes(
            base_url,
            token,
            creds.device_id,
            default_device_attributes(index),
            timeout=timeout,
        )
        devices.append(creds)
    return devices


def _stable_uuid(seed: str) -> str:
    return str(uuid.uuid5(uuid.NAMESPACE_DNS, seed))


def _data_key(
    name: str,
    label: str,
    color: str,
    units: str = "",
    is_timeseries: bool = True,
) -> dict[str, object]:
    settings: dict[str, object] = {}
    if is_timeseries:
        settings = {
            "yAxisId": "default",
            "showInLegend": True,
            "dataHiddenByDefault": False,
            "type": "line",
            "lineSettings": {
                "showLine": True,
                "step": False,
                "smooth": True,
                "lineType": "solid",
                "lineWidth": 2.5,
                "showPoints": True,
                "pointShape": "circle",
                "pointSize": 4,
            },
        }
    return {
        "name": name,
        "type": "timeseries",
        "label": label,
        "color": color,
        "settings": settings,
        "_hash": abs(hash((name, label, color))) % 1000000,
        "units": units,
        "decimals": 2,
    }


def _timeseries_widget(
    widget_id: str,
    title: str,
    alias_id: str,
    key_name: str,
    label: str,
    color: str,
    units: str,
    row: int,
    col: int,
    size_x: int = 8,
    size_y: int = 6,
) -> tuple[dict[str, object], dict[str, object]]:
    widget = {
        "id": widget_id,
        "typeFullFqn": "system.time_series_chart",
        "type": "timeseries",
        "sizeX": size_x,
        "sizeY": size_y,
        "row": row,
        "col": col,
        "config": {
            "datasources": [
                {
                    "type": "entity",
                    "name": "IoT Sensor Fleet",
                    "entityAliasId": alias_id,
                    "dataKeys": [_data_key(key_name, label, color, units)],
                }
            ],
            "timewindow": {
                "realtime": {"timewindowMs": 300000},
                "aggregation": {"type": "NONE", "limit": 2500},
            },
            "showTitle": True,
            "title": title,
            "dropShadow": True,
            "enableFullscreen": True,
            "units": units,
            "decimals": 2,
            "useDashboardTimewindow": True,
            "showTitleIcon": False,
            "settings": {
                "showLegend": True,
                "legendConfig": {
                    "direction": "column",
                    "position": "bottom",
                    "sortDataKeys": False,
                    "showMin": True,
                    "showMax": True,
                    "showAvg": True,
                    "showTotal": False,
                    "showLatest": True,
                },
                "thresholds": [],
                "dataZoom": True,
                "stack": False,
                "xAxis": {
                    "show": True,
                    "position": "bottom",
                    "showTickLabels": True,
                    "showTicks": True,
                    "showLine": True,
                    "showSplitLines": True,
                    "ticksFormat": {},
                },
                "yAxes": {
                    "default": {
                        "id": "default",
                        "order": 0,
                        "units": units,
                        "decimals": 2,
                        "show": True,
                        "position": "left",
                        "showTickLabels": True,
                        "showTicks": True,
                        "showLine": True,
                        "showSplitLines": True,
                    }
                },
                "showTooltip": True,
                "tooltipTrigger": "axis",
                "tooltipShowDate": True,
                "tooltipDateInterval": False,
                "noAggregationBarWidthSettings": {
                    "strategy": "group",
                    "groupWidth": {"relative": True, "relativeWidth": 2, "absoluteWidth": 1000},
                    "barWidth": {"relative": True, "relativeWidth": 2, "absoluteWidth": 1000},
                },
                "animation": {"animation": True},
            },
        },
    }
    layout_entry = {"sizeX": size_x, "sizeY": size_y, "row": row, "col": col}
    return widget, layout_entry


def _attribute_key(name: str, label: str, color: str) -> dict[str, object]:
    return {
        "name": name,
        "type": "attribute",
        "label": label,
        "color": color,
        "settings": {},
        "_hash": abs(hash(("attribute", name, label, color))) % 1000000,
    }


def _alarms_table_widget(
    widget_id: str,
    title: str,
    alias_id: str,
    row: int,
    col: int,
    size_x: int = 24,
    size_y: int = 6,
) -> tuple[dict[str, object], dict[str, object]]:
    widget = {
        "id": widget_id,
        "typeFullFqn": "system.alarm_widgets.alarms_table",
        "type": "alarm",
        "sizeX": size_x,
        "sizeY": size_y,
        "row": row,
        "col": col,
        "config": {
            "alarmSource": {
                "type": "entity",
                "name": "IoT Sensor Fleet",
                "entityAliasId": alias_id,
                "dataKeys": [
                    {"name": "createdTime", "type": "alarm", "label": "Created Time", "color": "#2196f3", "settings": {}},
                    {"name": "originatorName", "type": "alarm", "label": "Device", "color": "#4caf50", "settings": {}},
                    {"name": "type", "type": "alarm", "label": "Alarm Type", "color": "#f44336", "settings": {}},
                    {"name": "severity", "type": "alarm", "label": "Severity", "color": "#ff9800", "settings": {}},
                    {"name": "status", "type": "alarm", "label": "Status", "color": "#9c27b0", "settings": {}},
                ],
            },
            "alarmFilterConfig": {
                "statusList": ["ACTIVE", "CLEARED"],
                "severityList": [],
                "typeList": [],
                "assignedToCurrentUser": False,
            },
            "timewindow": {
                "realtime": {"timewindowMs": 86400000},
                "aggregation": {"type": "NONE", "limit": 2500},
            },
            "showTitle": True,
            "title": title,
            "dropShadow": True,
            "enableFullscreen": True,
            "useDashboardTimewindow": False,
            "settings": {
                "alarmsTitle": title,
                "enableSearch": True,
                "enableSelectColumnDisplay": True,
                "enableFilter": True,
                "allowAcknowledgment": True,
                "allowClear": True,
                "defaultPageSize": 10,
            },
        },
    }
    layout_entry = {"sizeX": size_x, "sizeY": size_y, "row": row, "col": col}
    return widget, layout_entry


def build_dashboard_payload(
    title: str,
    devices: list[DeviceCredentials],
    existing_dashboard: dict[str, object] | None = None,
    device_type: str = "iot-sensor",
) -> dict[str, object]:
    """Build a ThingsBoard dashboard definition for the simulated device fleet."""
    if not devices:
        raise ValueError("At least one device is required to build a dashboard.")

    alias_id = _stable_uuid(f"{title}:alias:iot_fleet")
    table_id = _stable_uuid(f"{title}:widget:fleet_table")
    temp_id = _stable_uuid(f"{title}:widget:temperature")
    humidity_id = _stable_uuid(f"{title}:widget:humidity")
    co2_id = _stable_uuid(f"{title}:widget:co2")
    pm25_id = _stable_uuid(f"{title}:widget:pm25")
    pressure_id = _stable_uuid(f"{title}:widget:pressure")
    rssi_id = _stable_uuid(f"{title}:widget:rssi")
    battery_id = _stable_uuid(f"{title}:widget:battery")
    alarms_id = _stable_uuid(f"{title}:widget:alarms")

    table_widget = {
        "id": table_id,
        "typeFullFqn": "system.cards.entities_table",
        "type": "latest",
        "sizeX": 24,
        "sizeY": 6,
        "row": 0,
        "col": 0,
        "config": {
            "datasources": [
                {
                    "type": "entity",
                    "name": "IoT Sensor Fleet",
                    "entityAliasId": alias_id,
                    "dataKeys": [
                        {
                            "name": "name",
                            "type": "entityField",
                            "label": "Device",
                            "color": "#2196f3",
                            "settings": {},
                        },
                        _attribute_key("location", "Location", "#546e7a"),
                        _attribute_key("model", "Model", "#78909c"),
                        _attribute_key("firmware", "Firmware", "#90a4ae"),
                        _data_key("temperature", "Temp", "#ef5350", "C", is_timeseries=False),
                        _data_key("humidity", "Humidity", "#42a5f5", "%", is_timeseries=False),
                        _data_key("co2", "CO2", "#ab47bc", "ppm", is_timeseries=False),
                        _data_key("pm25", "PM2.5", "#ffa726", "ug/m3", is_timeseries=False),
                        _data_key("pressure", "Pressure", "#26a69a", "hPa", is_timeseries=False),
                        _data_key("rssi", "RSSI", "#5c6bc0", "dBm", is_timeseries=False),
                        _data_key("battery", "Battery", "#66bb6a", "%", is_timeseries=False),
                    ],
                }
            ],
            "showTitle": True,
            "title": "Simulated IoT Devices (Attributes & Latest Telemetry)",
            "dropShadow": True,
            "enableFullscreen": True,
            "settings": {
                "entitiesTitle": "Simulated IoT Devices (Attributes & Latest Telemetry)",
                "enableSearch": True,
                "enableSelectColumnDisplay": True,
                "defaultPageSize": 10,
            },
        },
    }

    temp_widget, temp_layout = _timeseries_widget(
        temp_id, "Temperature (C)", alias_id, "temperature", "Temperature", "#ef5350", "C", row=6, col=0, size_x=6
    )
    humidity_widget, humidity_layout = _timeseries_widget(
        humidity_id, "Humidity (%)", alias_id, "humidity", "Humidity", "#42a5f5", "%", row=6, col=6, size_x=6
    )
    co2_widget, co2_layout = _timeseries_widget(
        co2_id, "CO2 (ppm)", alias_id, "co2", "CO2", "#ab47bc", "ppm", row=6, col=12, size_x=6
    )
    pm25_widget, pm25_layout = _timeseries_widget(
        pm25_id, "PM2.5 (ug/m3)", alias_id, "pm25", "PM2.5", "#ffa726", "ug/m3", row=6, col=18, size_x=6
    )
    pressure_widget, pressure_layout = _timeseries_widget(
        pressure_id, "Pressure (hPa)", alias_id, "pressure", "Pressure", "#26a69a", "hPa", row=12, col=0, size_x=8
    )
    rssi_widget, rssi_layout = _timeseries_widget(
        rssi_id, "Signal RSSI (dBm)", alias_id, "rssi", "RSSI", "#5c6bc0", "dBm", row=12, col=8, size_x=8
    )
    battery_widget, battery_layout = _timeseries_widget(
        battery_id, "Battery (%)", alias_id, "battery", "Battery", "#66bb6a", "%", row=12, col=16, size_x=8
    )
    alarms_widget, alarms_layout = _alarms_table_widget(
        alarms_id, "Device Alarms (Active & Cleared)", alias_id, row=18, col=0, size_x=24, size_y=6
    )

    configuration = {
        "description": "Live telemetry, metadata, and alarms from the edge IoT device simulator.",
        "widgets": {
            table_id: table_widget,
            temp_id: temp_widget,
            humidity_id: humidity_widget,
            co2_id: co2_widget,
            pm25_id: pm25_widget,
            pressure_id: pressure_widget,
            rssi_id: rssi_widget,
            battery_id: battery_widget,
            alarms_id: alarms_widget,
        },
        "states": {
            "default": {
                "name": title,
                "root": True,
                "layouts": {
                    "main": {
                        "widgets": {
                            table_id: {"sizeX": 24, "sizeY": 6, "row": 0, "col": 0},
                            temp_id: temp_layout,
                            humidity_id: humidity_layout,
                            co2_id: co2_layout,
                            pm25_id: pm25_layout,
                            pressure_id: pressure_layout,
                            rssi_id: rssi_layout,
                            battery_id: battery_layout,
                            alarms_id: alarms_layout,
                        },
                        "gridSettings": {
                            "backgroundColor": "#eeeeee",
                            "columns": 24,
                            "margin": 10,
                            "outerMargin": True,
                        },
                    }
                },
            }
        },
        "entityAliases": {
            alias_id: {
                "id": alias_id,
                "alias": "iot_fleet",
                "filter": {
                    "type": "deviceType",
                    "resolveMultiple": True,
                    "deviceType": device_type,
                    "deviceNameFilter": "",
                },
            }
        },
        "timewindow": {
            "displayValue": "",
            "selectedTab": 0,
            "realtime": {
                "realtimeType": 0,
                "interval": 1000,
                "timewindowMs": 300000,
            },
            "aggregation": {"type": "NONE", "limit": 2500},
        },
        "settings": {
            "stateControllerId": "entity",
            "showTitle": True,
            "showDashboardsSelect": True,
            "showEntitiesSelect": True,
            "showDashboardTimewindow": True,
            "showDashboardExport": True,
            "toolbarAlwaysOpen": True,
        },
    }

    payload: dict[str, object] = {"title": title, "configuration": configuration}
    if existing_dashboard and "id" in existing_dashboard:
        payload["id"] = existing_dashboard["id"]
        if "version" in existing_dashboard:
            payload["version"] = existing_dashboard["version"]
        if existing_dashboard.get("assignedCustomers") is not None:
            payload["assignedCustomers"] = existing_dashboard["assignedCustomers"]
    return payload


def find_dashboard_by_title(
    base_url: str,
    token: str,
    title: str,
    timeout: float = 10.0,
) -> dict[str, object] | None:
    """Return an existing tenant dashboard matching the exact title, or None."""
    query = urllib.parse.urlencode({"pageSize": 50, "page": 0, "textSearch": title})
    _, body = request_json(
        base_url,
        f"/api/tenant/dashboards?{query}",
        token=token,
        timeout=timeout,
    )
    if not isinstance(body, dict):
        return None
    for item in body.get("data", []):
        if isinstance(item, dict) and item.get("title") == title:
            dashboard_id = item["id"]["id"]
            _, full_dashboard = request_json(
                base_url,
                f"/api/dashboard/{dashboard_id}",
                token=token,
                timeout=timeout,
            )
            return full_dashboard if isinstance(full_dashboard, dict) else item
    return None


def ensure_dashboard(
    base_url: str,
    token: str,
    title: str,
    devices: list[DeviceCredentials],
    timeout: float = 10.0,
) -> dict[str, object]:
    """Create or update the ThingsBoard dashboard for the device fleet."""
    existing = find_dashboard_by_title(base_url, token, title, timeout=timeout)
    payload = build_dashboard_payload(title, devices, existing_dashboard=existing)
    _, saved = request_json(
        base_url,
        "/api/dashboard",
        method="POST",
        payload=payload,
        token=token,
        timeout=timeout,
    )
    if not isinstance(saved, dict) or "id" not in saved:
        raise RuntimeError(f"Failed to save ThingsBoard dashboard '{title}'.")
    return saved
