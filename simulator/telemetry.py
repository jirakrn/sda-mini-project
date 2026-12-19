"""Sensor telemetry generation and payload formatting."""

from dataclasses import dataclass
import json
import random
import time

SUPPORTED_FORMATS = ("thingsboard", "raw")


@dataclass
class SensorState:
    """Hold current sensor values for one simulated device."""

    device: str
    temperature: float
    humidity: float
    battery: float
    rng: random.Random

    @classmethod
    def create(cls, device: str, seed: int | None = None) -> "SensorState":
        """Create initial sensor readings for a device."""
        rng = random.Random(seed)
        return cls(
            device=device,
            temperature=round(rng.uniform(22.0, 28.0), 2),
            humidity=round(rng.uniform(45.0, 65.0), 2),
            battery=round(rng.uniform(85.0, 100.0), 2),
            rng=rng,
        )

    def next_reading(self, timestamp_ms: int | None = None) -> dict[str, object]:
        """Advance sensor state by one step and return a telemetry sample."""
        # Clamp each value to a realistic indoor sensor operating range.
        self.temperature = round(
            min(45.0, max(10.0, self.temperature + self.rng.uniform(-0.6, 0.6))),
            2,
        )
        self.humidity = round(
            min(95.0, max(20.0, self.humidity + self.rng.uniform(-1.5, 1.5))),
            2,
        )
        self.battery = round(
            max(5.0, self.battery - self.rng.uniform(0.01, 0.08)),
            2,
        )
        ts = int(time.time() * 1000) if timestamp_ms is None else int(timestamp_ms)
        return {
            "device": self.device,
            "ts": ts,
            "temperature": self.temperature,
            "humidity": self.humidity,
            "battery": self.battery,
        }


def encode_payload(reading: dict[str, object], payload_format: str = "thingsboard") -> str:
    """Encode a telemetry sample as JSON for ThingsBoard or an edge broker."""
    if payload_format not in SUPPORTED_FORMATS:
        raise ValueError(
            f"Unsupported payload format '{payload_format}'. "
            f"Choose one of: {', '.join(SUPPORTED_FORMATS)}."
        )
    if payload_format == "raw":
        return json.dumps(reading)

    # ThingsBoard MQTT uses {ts, values} to store the sample at the device timestamp.
    values = {key: value for key, value in reading.items() if key != "ts"}
    return json.dumps({"ts": reading["ts"], "values": values})
