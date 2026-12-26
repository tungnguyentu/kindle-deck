"""Tests for weather.py. No network is used."""

import tempfile
import unittest
from pathlib import Path

import weather

REPORT = {
    "current": {"temperature_2m": 11.4, "weather_code": 0, "is_day": 0},
    "daily": {
        "time": ["2026-12-27", "2026-12-28", "2026-12-29", "2026-12-30"],
        "weather_code": [0, 1, 3, 80],
        "temperature_2m_max": [18, 19.2, 23, 26],
        "temperature_2m_min": [9, 8, 10, 15.6],
    },
}


class WeatherTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "weather.json"
        self.urls = []

    def fetch(self, url):
        self.urls.append(url)
        return {"latitude": 1.5, "longitude": 2.5} if url == weather.LOCATE_URL else REPORT

    def test_detected_location(self):
        self.assertEqual(weather.fetch_weather(self.fetch, self.path), {
            "temp": 11, "text": "Trời quang", "icon": "moon",
            "days": [
                {"day": "T2", "icon": "sun", "max": 19, "min": 8},
                {"day": "T3", "icon": "cloud", "max": 23, "min": 10},
                {"day": "T4", "icon": "rain", "max": 26, "min": 16},
            ],
        })
        self.assertEqual(self.urls[0], weather.LOCATE_URL)
        self.assertIn("latitude=1.5&longitude=2.5", self.urls[1])

    def test_pinned_location_skips_detection(self):
        self.path.write_text('{"name": "X", "latitude": 10, "longitude": 20}')
        weather.fetch_weather(self.fetch, self.path)
        self.assertEqual(len(self.urls), 1)
        self.assertIn("latitude=10.0&longitude=20.0", self.urls[0])

    def test_bad_location_is_an_error(self):
        with self.assertRaises(ValueError):
            weather.locate(lambda url: {"latitude": 999, "longitude": 0}, self.path)

    def test_missing_code_and_forecast(self):
        self.assertEqual(
            weather.describe({"current": {"temperature_2m": -0.4}}),
            {"temp": 0, "text": "", "icon": "cloud", "days": []},
        )

    def test_cache_keeps_last_reading_then_expires(self):
        now, fail = [0.0], [False]

        def source():
            if fail[0]:
                raise OSError("offline")
            return "11 °C"

        cache = weather.WeatherCache(source, lambda: now[0])
        self.assertIsNone(cache.current())
        self.assertTrue(cache.refresh())
        fail[0] = True
        now[0] = weather.MAX_AGE_SECONDS - 1
        self.assertFalse(cache.refresh())
        self.assertEqual(cache.current(), "11 °C")
        now[0] = weather.MAX_AGE_SECONDS
        self.assertIsNone(cache.current())

    def test_every_icon_has_a_file(self):
        icons = Path(__file__).parent.parent / "kindledeck.koplugin/icons"
        for code in list(weather.CONDITIONS) + [None]:
            for night in (True, False):
                self.assertTrue((icons / f"{weather.icon(code, night)}.svg").is_file())


if __name__ == "__main__":
    unittest.main()
