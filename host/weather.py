"""Current weather from the same sources as the Omarchy weather panel."""

from __future__ import annotations

import json
import logging
import threading
import time
import urllib.parse
import urllib.request
from datetime import date
from pathlib import Path
from typing import Any

LOCATION_FILE = Path.home() / ".local/state/omarchy/settings/weather.json"
LOCATE_URL = "https://geo.omarchy.org/"
FORECAST_URL = "https://api.open-meteo.com/v1/forecast"
REFRESH_SECONDS = 15 * 60
RETRY_SECONDS = 2 * 60
MAX_AGE_SECONDS = 3 * 3600

# WMO weather codes, as returned by Open-Meteo.
CONDITIONS = {
    0: "Trời quang", 1: "Ít mây", 2: "Có mây", 3: "Nhiều mây",
    45: "Sương mù", 48: "Sương mù",
    51: "Mưa phùn", 53: "Mưa phùn", 55: "Mưa phùn", 56: "Mưa phùn", 57: "Mưa phùn",
    61: "Mưa nhỏ", 63: "Mưa vừa", 65: "Mưa to", 66: "Mưa lạnh", 67: "Mưa lạnh",
    71: "Tuyết", 73: "Tuyết", 75: "Tuyết", 77: "Tuyết",
    80: "Mưa rào", 81: "Mưa rào", 82: "Mưa rào to", 85: "Tuyết", 86: "Tuyết",
    95: "Mưa dông", 96: "Mưa dông", 99: "Mưa dông",
}

WEEKDAYS = ("T2", "T3", "T4", "T5", "T6", "T7", "CN")


def icon(code: Any, night: bool = False) -> str:
    """Icon name for a WMO code. The names match kindledeck.koplugin/icons."""
    if code in (0, 1):
        return "moon" if night else "sun"
    if code in (45, 48):
        return "fog"
    if code in (71, 73, 75, 77, 85, 86):
        return "snow"
    if code in (95, 96, 99):
        return "storm"
    return "rain" if code in CONDITIONS and code >= 51 else "cloud"


def get_json(url: str) -> Any:
    request = urllib.request.Request(url, headers={"User-Agent": "weather-client/1.0"})
    with urllib.request.urlopen(request, timeout=8) as response:
        return json.loads(response.read(64 * 1024))


def coordinates(data: Any) -> tuple[float, float] | None:
    try:
        lat, lon = float(data["latitude"]), float(data["longitude"])
    except (KeyError, TypeError, ValueError):
        return None
    return (lat, lon) if abs(lat) <= 90 and abs(lon) <= 180 else None


def locate(fetch=get_json, path: Path = LOCATION_FILE) -> tuple[float, float]:
    """The place pinned in the Omarchy panel, else the detected one."""
    try:
        place = coordinates(json.loads(path.read_text()))
    except (OSError, ValueError):
        place = None
    # ponytail: a hand-written file with only a name uses the detected place.
    place = place or coordinates(fetch(LOCATE_URL))
    if place is None:
        raise ValueError("no location")
    return place


def forecast_days(report: Any) -> list[dict[str, Any]]:
    """Up to three days after today. Today is the first day of the report."""
    daily = report.get("daily") or {}
    rows = zip(
        daily.get("time", []), daily.get("weather_code", []),
        daily.get("temperature_2m_max", []), daily.get("temperature_2m_min", []),
    )
    return [
        {"day": WEEKDAYS[date.fromisoformat(day).weekday()], "icon": icon(code),
         "max": round(high), "min": round(low)}
        for day, code, high, low in list(rows)[1:4]
    ]


def describe(report: Any) -> dict[str, Any]:
    current = report["current"]
    code = current.get("weather_code")
    return {
        "temp": round(float(current["temperature_2m"])),
        "text": CONDITIONS.get(code, ""),
        "icon": icon(code, current.get("is_day") == 0),
        "days": forecast_days(report),
    }


def fetch_weather(fetch=get_json, path: Path = LOCATION_FILE) -> dict[str, Any]:
    lat, lon = locate(fetch, path)
    query = urllib.parse.urlencode({
        "latitude": lat, "longitude": lon,
        "current": "temperature_2m,weather_code,is_day",
        "daily": "weather_code,temperature_2m_max,temperature_2m_min",
        "forecast_days": 4, "timezone": "auto",
    })
    return describe(fetch(f"{FORECAST_URL}?{query}"))


class WeatherCache:
    """Refreshes in the background so that a slow network never delays /state."""

    def __init__(self, source=fetch_weather, clock=time.monotonic) -> None:
        self.source, self.clock = source, clock
        self.value: tuple[dict[str, Any], float] | None = None

    def refresh(self) -> bool:
        try:
            self.value = (self.source(), self.clock())
            return True
        except Exception as exc:  # any source failure keeps the last reading
            logging.getLogger("kindle_deck").info("weather error: %s", type(exc).__name__)
            return False

    def current(self) -> dict[str, Any] | None:
        value = self.value
        if value and self.clock() - value[1] < MAX_AGE_SECONDS:
            return value[0]
        return None

    def start(self) -> None:
        def loop() -> None:
            while True:
                time.sleep(REFRESH_SECONDS if self.refresh() else RETRY_SECONDS)

        threading.Thread(target=loop, name="weather", daemon=True).start()
