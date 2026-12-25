"""Visit Reno Tahoe, the regional tourism calendar.

The widest single source for this area: casinos, theatres, bars and community
events, many submitted by the organisers. The listing page embeds every event
as JSON (a Next.js data stream), including exact start times, but not the
venue - that is on each event's own page, fetched once and then cached.
"""
from __future__ import annotations

import json
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Iterator, Optional
from zoneinfo import ZoneInfo

from ..models import Event
from .base import Budget, Source, cached_get, classify, http_get

log = logging.getLogger(__name__)

TZ = ZoneInfo("America/Los_Angeles")
BASE = "https://www.visitrenotahoe.com"
_CHUNK = re.compile(r'self\.__next_f\.push\(\[1,("(?:[^"\\]|\\.)*")\]\)')
CATEGORY = {
    "live-music": "music", "comedy": "comedy", "casino-shows": "arts",
    "arts-culture": "arts", "food-drink": "food", "sports": "sports",
    "family-friendly": "family", "outdoors": "outdoors", "nightlife": "nightlife",
}


def _stream(html: str) -> str:
    return "".join(json.loads(c) for c in _CHUNK.findall(html))


def _instant(value: Optional[str]) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")) if value else None
    except ValueError:
        return None


class VisitRenoTahoeSource(Source):
    name = "visit_reno_tahoe"

    def __init__(self, *, venues, horizon_days: int = 90,
                 max_detail_fetches: int = 40, **cfg: Any) -> None:
        super().__init__(**cfg)
        self.venues = venues
        self.horizon_days = horizon_days
        self.max_detail_fetches = max_detail_fetches

    @staticmethod
    def listing(html: str) -> list[dict[str, Any]]:
        text = _stream(html)
        best: list[dict[str, Any]] = []
        for m in re.finditer(r'"events":\[', text):
            try:
                found, _ = json.JSONDecoder().raw_decode(text[m.end() - 1:])
            except ValueError:
                continue
            if len(found) > len(best):
                best = found
        return best

    @staticmethod
    def place(html: str) -> tuple[Optional[str], Optional[str]]:
        m = re.search(r'"locationReference":(\{[^{}]*\})', _stream(html))
        ref = json.loads(m.group(1)) if m else {}
        return ref.get("text"), ref.get("address")

    @staticmethod
    def real_time(start: datetime, category: str) -> tuple[datetime, bool]:
        """Exactly noon is this calendar's placeholder for "time not given":
        it lists evening concerts at 12:00. Say so, and assume 8pm for the
        kinds of event that happen at night."""
        local = start.astimezone(TZ)
        if (local.hour, local.minute) != (12, 0):
            return start, False
        if category in ("music", "comedy", "nightlife"):
            start = local.replace(hour=20).astimezone(timezone.utc)
        return start, True

    def fetch(self) -> Iterator[Event]:
        now = datetime.now(timezone.utc)
        limit = now + timedelta(days=self.horizon_days)
        budget = Budget(self.max_detail_fetches)
        unplaced = 0
        for raw in self.listing(http_get(f"{BASE}/events").text):
            when = []
            for d in raw.get("dates") or []:
                start, end = _instant(d.get("startDate")), _instant(d.get("endDate"))
                if start and start <= limit and (end or start + timedelta(hours=4)) >= now:
                    when.append((start, end if end and end > start else None))
            if not when:
                continue
            url = f"{BASE}/events/{raw['slug']}"
            html = cached_get(url, ttl_seconds=86400, budget=budget)
            if html is None:
                continue
            name, address = self.place(html)
            venue = self.venues.resolve(name, address)
            if venue is None:
                unplaced += 1
                log.debug("visit_reno_tahoe: cannot place %r at %r / %r",
                          raw.get("title"), name, address)
                continue
            slugs = [c.get("slug") for c in raw.get("categories") or []]
            title = (raw.get("title") or "Untitled").strip()
            category = next((CATEGORY[s] for s in slugs if s in CATEGORY), None)
            category = category or classify(title, " ".join(s or "" for s in slugs))
            for start, end in when:
                sid = f"{raw['slug']}:{start.date().isoformat()}"
                start, guessed = self.real_time(start, category)
                yield Event(
                    source=self.name, source_id=sid,
                    title=title, start_utc=start,
                    end_utc=end if end and end > start else None, venue=venue,
                    category=category, start_is_estimated=guessed,
                    description=raw.get("excerpt"), url=raw.get("websiteLink") or url,
                    is_free="free-events" in slugs,
                )
        if unplaced:
            log.warning("visit_reno_tahoe: %d events had no usable location", unplaced)
