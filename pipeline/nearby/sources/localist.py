"""Localist calendars, used by universities. UNR's covers lectures, recitals,
galleries and Wolf Pack games. Documented public API, no key."""
from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Iterator

from ..models import Event, Venue
from .base import Source, classify, http_get

log = logging.getLogger(__name__)


class LocalistSource(Source):
    def __init__(self, *, name: str, base_url: str, venues, horizon_days: int = 90,
                 **cfg: Any) -> None:
        super().__init__(**cfg)
        self.name, self.venues = name, venues
        self.base_url = base_url.rstrip("/")
        self.horizon_days = horizon_days

    def fetch(self) -> Iterator[Event]:
        page = 1
        while page <= 20:
            body = http_get(f"{self.base_url}/api/2/events",
                            params={"days": self.horizon_days, "pp": 100, "page": page}).json()
            for wrapped in body.get("events") or []:
                yield from self.parse(wrapped["event"])
            if page >= int((body.get("page") or {}).get("total") or 1):
                return
            page += 1

    def parse(self, raw: dict[str, Any]) -> Iterator[Event]:
        if raw.get("experience") == "virtual" or raw.get("private"):
            return
        geo = raw.get("geo") or {}
        name = raw.get("location_name") or raw.get("location")
        if geo.get("latitude") and geo.get("longitude"):
            venue = Venue(name=name or geo.get("street") or "See event page",
                          lat=float(geo["latitude"]), lon=float(geo["longitude"]),
                          address=raw.get("address") or geo.get("street"),
                          city=geo.get("city"), state=geo.get("state"))
        else:
            venue = self.venues.resolve(name, raw.get("address"))
        if venue is None:
            return
        kinds = [t.get("name", "") for t in (raw.get("filters") or {}).get("event_types") or []]
        for wrapped in raw.get("event_instances") or []:
            inst = wrapped["event_instance"]
            # An all-day entry has no time to alert on; skip rather than invent one.
            if inst.get("all_day") or not inst.get("start"):
                continue
            start = datetime.fromisoformat(inst["start"]).astimezone(timezone.utc)
            end = datetime.fromisoformat(inst["end"]).astimezone(timezone.utc) if inst.get("end") else None
            yield Event(
                source=self.name, source_id=f"{raw['id']}:{inst['id']}",
                title=raw["title"], start_utc=start, end_utc=end, venue=venue,
                category=classify(raw["title"], " ".join(kinds), default="community"),
                description=" ".join((raw.get("description_text") or "").split())[:600] or None,
                url=raw.get("localist_url"), is_free=bool(raw.get("free")),
            )
