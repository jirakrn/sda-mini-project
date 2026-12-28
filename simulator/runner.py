"""Multi-threaded edge IoT device simulator runner."""

from dataclasses import dataclass
import argparse
import logging
import os
import signal
import ssl
import threading
import time
from typing import Callable
import urllib.parse

import paho.mqtt.client as mqtt

from simulator.telemetry import SensorState, encode_payload
from simulator.thingsboard import (
    DeviceCredentials,
    ensure_dashboard,
    ensure_fleet,
    login,
)

LOGGER = logging.getLogger("simulator")
DEFAULT_TB_USER = "tenant@thingsboard.org"
DEFAULT_TB_PASSWORD = "tenant"
CONNECT_TIMEOUT_SECONDS = 10.0
MAX_CONSECUTIVE_PUBLISH_ERRORS = 3


@dataclass(frozen=True)
class SimulatorConfig:
    """Configuration for the multi-threaded IoT simulator."""

    devices: int = 3
    interval: float = 2.0
    count: int = 0
    duration: float = 0.0
    mode: str = "local"
    tb_url: str = "http://localhost:9090"
    tb_user: str = DEFAULT_TB_USER
    tb_password: str = DEFAULT_TB_PASSWORD
    mqtt_host: str | None = None
    mqtt_port: int | None = None
    topic: str = "v1/devices/me/telemetry"
    payload_format: str | None = None
    tokens: tuple[str, ...] = ()
    device_prefix: str = "iot-sensor"
    dashboard_title: str = "IoT Sensor Fleet"
    create_dashboard: bool = True
    ca_cert: str | None = None
    dry_run: bool = False

    def resolved_mqtt_host(self) -> str:
        """Determine the MQTT broker hostname from config or ThingsBoard URL."""
        if self.mqtt_host:
            return self.mqtt_host
        parsed = urllib.parse.urlparse(self.tb_url)
        return parsed.hostname or "localhost"

    def resolved_mqtt_port(self) -> int:
        """Determine the MQTT port for local or cloud mode."""
        if self.mqtt_port is not None:
            return self.mqtt_port
        return 8883 if self.mode == "cloud" else 1883

    def resolved_payload_format(self) -> str:
        """Determine the JSON payload format from config or MQTT topic."""
        if self.payload_format:
            return self.payload_format
        return "thingsboard" if self.topic == "v1/devices/me/telemetry" else "raw"


@dataclass
class DeviceResult:
    """Track published messages and errors for one device thread."""

    device: str
    sent: int = 0
    errors: list[str] | None = None

    def add_error(self, message: str) -> None:
        if self.errors is None:
            self.errors = []
        self.errors.append(message)


def create_mqtt_client(
    device_name: str,
    access_token: str | None,
    use_tls: bool,
    ca_cert: str | None = None,
    client_factory: Callable[..., mqtt.Client] | None = None,
) -> mqtt.Client:
    """Create and configure a Paho MQTT v2 client for one simulated device."""
    factory = client_factory or mqtt.Client
    client = factory(mqtt.CallbackAPIVersion.VERSION2, client_id=device_name)
    if access_token:
        client.username_pw_set(access_token)
    if use_tls:
        if ca_cert:
            client.tls_set(ca_certs=ca_cert, cert_reqs=ssl.CERT_REQUIRED)
        else:
            client.tls_set(cert_reqs=ssl.CERT_REQUIRED)
    return client


def _run_device_loop(
    target: DeviceCredentials,
    config: SimulatorConfig,
    stop_event: threading.Event,
    result: DeviceResult,
    seed: int,
    client_factory: Callable[..., mqtt.Client] | None = None,
) -> None:
    """Publish sensor readings from one device thread until stopped or finished."""
    state = SensorState.create(target.name, seed=seed)
    payload_format = config.resolved_payload_format()
    deadline = (
        time.monotonic() + config.duration if config.duration > 0 else None
    )

    client: mqtt.Client | None = None
    if not config.dry_run:
        host = config.resolved_mqtt_host()
        port = config.resolved_mqtt_port()
        connected = threading.Event()
        connect_error: list[str] = []

        def on_connect(_client, _userdata, _flags, reason_code, _properties=None) -> None:
            if reason_code != 0:
                connect_error.append(str(reason_code))
            connected.set()

        client = create_mqtt_client(
            device_name=target.name,
            access_token=target.access_token or None,
            use_tls=config.mode == "cloud",
            ca_cert=config.ca_cert,
            client_factory=client_factory,
        )
        client.on_connect = on_connect
        try:
            client.connect(host, port, keepalive=30)
            client.loop_start()
            if not connected.wait(timeout=CONNECT_TIMEOUT_SECONDS):
                raise TimeoutError(
                    f"timed out waiting for MQTT CONNACK from {host}:{port}"
                )
            if connect_error:
                raise RuntimeError(f"MQTT broker rejected connection: {connect_error[0]}")
        except Exception as error:
            try:
                client.disconnect()
            except Exception:
                pass
            try:
                client.loop_stop()
            except Exception:
                pass
            result.add_error(f"connect failed: {error}")
            LOGGER.error("[%s] MQTT connect failed: %s", target.name, error)
            return

    consecutive_errors = 0
    try:
        while not stop_event.is_set():
            if config.count > 0 and result.sent >= config.count:
                break
            if deadline is not None and time.monotonic() >= deadline:
                break

            reading = state.next_reading()
            payload = encode_payload(reading, payload_format=payload_format)
            if client is None:
                LOGGER.info("[%s] dry-run %s", target.name, payload)
                result.sent += 1
            else:
                try:
                    info = client.publish(config.topic, payload, qos=1)
                    info.wait_for_publish(timeout=10.0)
                    if info.rc != mqtt.MQTT_ERR_SUCCESS:
                        raise RuntimeError(f"MQTT publish failed with code {info.rc}")
                    consecutive_errors = 0
                    result.sent += 1
                    LOGGER.info(
                        "[%s] sent temp=%.2fC hum=%.2f%% co2=%.1fppm pm25=%.1fug/m3 press=%.2fhPa rssi=%.1fdBm bat=%.2f%%",
                        target.name,
                        reading["temperature"],
                        reading["humidity"],
                        reading["co2"],
                        reading["pm25"],
                        reading["pressure"],
                        reading["rssi"],
                        reading["battery"],
                    )
                except Exception as error:
                    consecutive_errors += 1
                    result.add_error(str(error))
                    LOGGER.error("[%s] publish failed: %s", target.name, error)
                    if consecutive_errors >= MAX_CONSECUTIVE_PUBLISH_ERRORS:
                        LOGGER.error(
                            "[%s] stopping after %d consecutive publish errors",
                            target.name,
                            consecutive_errors,
                        )
                        break

            if config.count > 0 and result.sent >= config.count:
                break
            if deadline is not None and time.monotonic() >= deadline:
                break
            if stop_event.wait(config.interval):
                break
    finally:
        if client is not None:
            try:
                client.disconnect()
            finally:
                client.loop_stop()


def resolve_targets(config: SimulatorConfig) -> tuple[list[DeviceCredentials], str | None]:
    """Resolve simulated devices from explicit tokens, dry-run, or ThingsBoard REST API."""
    if config.tokens:
        if len(config.tokens) < config.devices:
            raise ValueError(
                f"Provided {len(config.tokens)} token(s), but {config.devices} device(s) requested."
            )
        targets = [
            DeviceCredentials(
                device_id="",
                name=f"{config.device_prefix}-{index:02d}",
                access_token=config.tokens[index - 1],
            )
            for index in range(1, config.devices + 1)
        ]
        return targets, None

    if config.dry_run:
        targets = [
            DeviceCredentials(
                device_id=f"dry-run-{index:02d}",
                name=f"{config.device_prefix}-{index:02d}",
                access_token="dry-run-token",
            )
            for index in range(1, config.devices + 1)
        ]
        return targets, None

    if (
        config.mode == "cloud"
        and config.tb_user == DEFAULT_TB_USER
        and config.tb_password == DEFAULT_TB_PASSWORD
    ):
        raise ValueError(
            "Cloud mode requires explicit --tokens or non-default --tb-user/--tb-password credentials."
        )

    token = login(config.tb_url, config.tb_user, config.tb_password)
    targets = ensure_fleet(
        config.tb_url,
        token,
        count=config.devices,
        prefix=config.device_prefix,
    )
    dashboard_url: str | None = None
    if config.create_dashboard:
        dashboard = ensure_dashboard(
            config.tb_url,
            token,
            title=config.dashboard_title,
            devices=targets,
        )
        dashboard_id = dashboard["id"]["id"]
        dashboard_url = f"{config.tb_url.rstrip('/')}/dashboards/{dashboard_id}"
    return targets, dashboard_url


def run_simulation(
    config: SimulatorConfig,
    targets: list[DeviceCredentials] | None = None,
    stop_event: threading.Event | None = None,
    client_factory: Callable[..., mqtt.Client] | None = None,
) -> list[DeviceResult]:
    """Run one worker thread per simulated device until stopped or complete."""
    if config.devices < 1:
        raise ValueError("devices must be at least 1.")
    if config.interval < 0:
        raise ValueError("interval must be zero or positive.")

    dashboard_url: str | None = None
    if targets is None:
        targets, dashboard_url = resolve_targets(config)

    if dashboard_url:
        LOGGER.info("Dashboard ready: %s", dashboard_url)

    active_stop = stop_event or threading.Event()
    results = [DeviceResult(device=target.name) for target in targets]
    threads: list[threading.Thread] = []

    for index, (target, result) in enumerate(zip(targets, results), start=1):
        thread = threading.Thread(
            target=_run_device_loop,
            args=(target, config, active_stop, result, index, client_factory),
            name=f"device-{target.name}",
            daemon=False,
        )
        threads.append(thread)
        thread.start()

    for thread in threads:
        thread.join()

    return results


def build_parser() -> argparse.ArgumentParser:
    """Create the command-line argument parser for the simulator."""
    parser = argparse.ArgumentParser(
        prog="python -m simulator",
        description="Simulate multiple IoT devices sending MQTT telemetry to ThingsBoard.",
    )
    parser.add_argument(
        "--devices",
        type=int,
        default=int(os.environ.get("SIMULATOR_DEVICES", "3")),
        help="Number of concurrent simulated devices (one thread per device).",
    )
    parser.add_argument(
        "--interval",
        type=float,
        default=float(os.environ.get("SIMULATOR_INTERVAL", "2.0")),
        help="Seconds between telemetry messages for each device.",
    )
    parser.add_argument(
        "--count",
        type=int,
        default=int(os.environ.get("SIMULATOR_COUNT", "0")),
        help="Messages per device before exit (0 runs until interrupted).",
    )
    parser.add_argument(
        "--duration",
        type=float,
        default=float(os.environ.get("SIMULATOR_DURATION", "0")),
        help="Total seconds before exit (0 sets no time limit).",
    )
    parser.add_argument(
        "--mode",
        choices=("local", "cloud"),
        default=os.environ.get("SIMULATOR_MODE") or "local",
        help="Transport mode: local uses plain MQTT; cloud uses MQTT over TLS.",
    )
    parser.add_argument(
        "--tb-url",
        default=os.environ.get("TB_BASE_URL") or "http://localhost:9090",
        help="ThingsBoard HTTP base URL for provisioning and dashboard setup.",
    )
    parser.add_argument(
        "--tb-user",
        default=os.environ.get("TB_TENANT_USER") or DEFAULT_TB_USER,
        help="ThingsBoard tenant username.",
    )
    parser.add_argument(
        "--tb-password",
        default=os.environ.get("TB_TENANT_PASSWORD") or DEFAULT_TB_PASSWORD,
        help="ThingsBoard tenant password.",
    )
    parser.add_argument(
        "--mqtt-host",
        default=os.environ.get("MQTT_HOST") or None,
        help="MQTT broker hostname (defaults to ThingsBoard URL host).",
    )
    parser.add_argument(
        "--mqtt-port",
        type=int,
        default=(
            int(os.environ["MQTT_PORT"]) if os.environ.get("MQTT_PORT") else None
        ),
        help="MQTT broker port (defaults to 1883 local, 8883 cloud).",
    )
    parser.add_argument(
        "--topic",
        default=os.environ.get("MQTT_TOPIC", "v1/devices/me/telemetry"),
        help="MQTT publish topic.",
    )
    parser.add_argument(
        "--payload-format",
        choices=("thingsboard", "raw"),
        default=None,
        help="JSON payload structure (defaults to thingsboard for v1/devices/me/telemetry).",
    )
    parser.add_argument(
        "--tokens",
        default=os.environ.get("SIMULATOR_TOKENS", ""),
        help="Comma-separated device access tokens to skip REST API provisioning.",
    )
    parser.add_argument(
        "--device-prefix",
        default=os.environ.get("SIMULATOR_DEVICE_PREFIX", "iot-sensor"),
        help="Name prefix for provisioned devices.",
    )
    parser.add_argument(
        "--dashboard-title",
        default=os.environ.get("SIMULATOR_DASHBOARD_TITLE", "IoT Sensor Fleet"),
        help="Title of the ThingsBoard dashboard to create or update.",
    )
    parser.add_argument(
        "--no-dashboard",
        action="store_true",
        help="Skip creating or updating the ThingsBoard dashboard.",
    )
    parser.add_argument(
        "--ca-cert",
        default=os.environ.get("MQTT_CA_CERT") or None,
        help="Path to CA certificate file for cloud TLS mode.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Generate and log telemetry locally without network connections.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    """CLI entry point for the edge IoT device simulator."""
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
    )
    args = build_parser().parse_args(argv)
    tokens = tuple(t.strip() for t in args.tokens.split(",") if t.strip())
    config = SimulatorConfig(
        devices=args.devices,
        interval=args.interval,
        count=args.count,
        duration=args.duration,
        mode=args.mode,
        tb_url=args.tb_url,
        tb_user=args.tb_user,
        tb_password=args.tb_password,
        mqtt_host=args.mqtt_host,
        mqtt_port=args.mqtt_port,
        topic=args.topic,
        payload_format=args.payload_format,
        tokens=tokens,
        device_prefix=args.device_prefix,
        dashboard_title=args.dashboard_title,
        create_dashboard=not args.no_dashboard,
        ca_cert=args.ca_cert,
        dry_run=args.dry_run,
    )

    stop_event = threading.Event()

    def _handle_signal(_signum: int, _frame: object) -> None:
        LOGGER.info("Stop signal received; shutting down device threads.")
        stop_event.set()

    signal.signal(signal.SIGINT, _handle_signal)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, _handle_signal)

    results = run_simulation(config, stop_event=stop_event)
    total_sent = sum(result.sent for result in results)
    total_errors = sum(len(result.errors or []) for result in results)
    LOGGER.info(
        "Simulator finished: %d device(s), %d message(s) sent, %d error(s).",
        len(results),
        total_sent,
        total_errors,
    )
    return 1 if total_errors > 0 else 0
