"""Turn a venue name or street address into coordinates.

Many good local calendars publish a venue name and an address but no
coordinates, and an event without coordinates cannot go on a map or in a
geofence. Two steps, most trustworthy first:

1. `venues.yaml`, a hand-checked list of the places that host most events.
2. The US Census geocoder (free, no key), for anything with a street address.

Anything neither can place is dropped, never guessed: a pin in the wrong place
produces an arrival alert in the wrong place.
"""
from __future__ import annotations

import json
import logging
import re
import threading
import time
from html import unescape
from pathlib import Path
from typing import Any, Optional

import yaml

from .models import Venue

log = logging.getLogger(__name__)

GEOCODER = "https://geocoding.geo.census.gov/geocoder/locations/onelineaddress"
_MISS_TTL = 7 * 86400
_JUNK = re.compile(r"[^a-z0-9 ]+")


def _norm(name: str) -> str:
    n = unescape(name).lower().replace("&", " and ").replace("\u2019", "").replace("'", "")
    n = " ".join(_JUNK.sub(" ", n).split())
    return n[4:] if n.startswith("the ") else n


_SIDE = {"n": "N", "north": "N", "s": "S", "south": "S",
         "e": "E", "east": "E", "w": "W", "west": "W"}


def _same_street_side(asked: str, matched: str) -> bool:
    """The geocoder will answer "555 E 4th St" with 555 WEST 4th, a mile away.
    Accept a match only if house number and any compass direction agree."""
    def parts(text: str) -> tuple[Optional[str], Optional[str]]:
        m = re.search(r"\b(\d+)\s+(?:([A-Za-z]+)\.?\s)?", text)
        return (m[1], _SIDE.get((m[2] or "").lower())) if m else (None, None)

    number, side = parts(asked)
    got_number, got_side = parts(matched)
    return number == got_number and (side is None or got_side is None or side == got_side)


class VenueBook:
    def __init__(self, path: Optional[Path] = None, cache_dir: Optional[Path] = None,
                 max_lookups: int = 40) -> None:
        self._entries: list[tuple[str, dict[str, Any]]] = []
        if path and path.exists():
            for v in yaml.safe_load(path.read_text(encoding="utf-8")) or []:
                for alias in [v["name"], *v.get("aliases", [])]:
                    self._entries.append((_norm(alias), v))
        # Longest first, so the most specific alias wins.
        self._entries.sort(key=lambda e: -len(e[0]))
        self._cache_path = cache_dir / "geocode.json" if cache_dir else None
        self._cache: dict[str, Any] = {}
        if self._cache_path and self._cache_path.exists():
            try:
                self._cache = json.loads(self._cache_path.read_text(encoding="utf-8"))
            except ValueError:
                log.warning("geocode cache is unreadable - starting again")
        self._lookups_left = max_lookups
        self._lock = threading.Lock()

    def known(self, name: Optional[str], city: Optional[str] = None) -> Optional[dict[str, Any]]:
        """Match on the whole name, or on a multi-word alias inside it
        ("Grand Theatre at Grand Sierra Resort")."""
        if not name:
            return None
        n = _norm(name)
        for alias, v in self._entries:
            whole = n == alias
            inside = len(alias.split()) >= 2 and f" {alias} " in f" {n} "
            if not (whole or inside):
                continue
            if city and city.strip().casefold() not in {
                c.casefold() for c in [v["city"], *v.get("city_aliases", [])]
            }:
                continue
            return v
        return None

    def resolve(self, name: Optional[str], address: Optional[str] = None,
                city: Optional[str] = None, state: Optional[str] = None,
                zip_code: Optional[str] = None) -> Optional[Venue]:
        name = unescape(name).strip() if name else None
        hit = self.known(name, city)
        if hit:
            return Venue(name=name or hit["name"], lat=hit["lat"], lon=hit["lon"],
                         address=address or hit.get("address"), city=hit["city"],
                         state=hit["state"])
        # The geocoder needs a house number; "Downtown Reno" would match junk.
        if not address or not re.search(r"\d+\s+\S+", address):
            return None
        line = address.strip()
        if city and city.lower() not in line.lower():
            line += f", {city}"
        if state and not re.search(rf"\b{re.escape(state)}\b", line):
            line += f", {state}"
        if zip_code and zip_code not in line:
            line += f" {zip_code}"
        if not (city or line.count(",") >= 1):
            return None  # no town at all: could be anywhere
        found = self._geocode(line)
        if not found:
            return None
        return Venue(name=name or address, lat=found[0], lon=found[1],
                     address=address, city=city, state=state)

    def _geocode(self, line: str) -> Optional[tuple[float, float]]:
        from .sources.base import http_get

        key = " ".join(line.lower().split())
        with self._lock:
            hit = self._cache.get(key)
            if hit and (hit.get("lat") is not None or time.time() - hit["at"] < _MISS_TTL):
                return (hit["lat"], hit["lon"]) if hit.get("lat") is not None else None
            if self._lookups_left <= 0:
                return None  # the next run picks up where this one stopped
            self._lookups_left -= 1
        try:
            body = http_get(GEOCODER, params={
                "address": line, "benchmark": "Public_AR_Current", "format": "json",
            }, check_robots=False, retries=2, timeout=12).json()
        except Exception as exc:  # noqa: BLE001 - do not cache an outage as a miss
            log.warning("geocoder failed for %r: %s", line, exc)
            return None
        matches = [m for m in (body.get("result") or {}).get("addressMatches") or []
                   if _same_street_side(line, m.get("matchedAddress") or "")]
        entry: dict[str, Any] = {"at": time.time()}
        if matches:
            c = matches[0]["coordinates"]
            entry.update(lat=round(float(c["y"]), 6), lon=round(float(c["x"]), 6))
        with self._lock:
            self._cache[key] = entry
        return (entry["lat"], entry["lon"]) if matches else None

    def snap(self, venue: Venue) -> None:
        """Give every source the same coordinates for a known place, so the
        same show from two feeds lands on one pin and deduplicates."""
        hit = self.known(venue.name, venue.city)
        if hit:
            venue.lat, venue.lon = hit["lat"], hit["lon"]

    def save(self) -> None:
        if self._cache_path:
            self._cache_path.parent.mkdir(parents=True, exist_ok=True)
            self._cache_path.write_text(json.dumps(self._cache), encoding="utf-8")
