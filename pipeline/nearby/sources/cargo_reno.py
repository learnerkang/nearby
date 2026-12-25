"""Cargo Concert Hall (Whitney Peak Hotel, Reno) - Webflow CMS.

The listing gives a full date but no time; each show's page has the door and
show times. When neither is published we fall back to the venue's usual 8pm
doors with start_is_estimated set.
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Iterator, Optional
from urllib.parse import urljoin
from zoneinfo import ZoneInfo

from bs4 import BeautifulSoup

from ..models import Event, Venue
from .base import Budget, Source, cached_get, classify, http_get, parse_cost

log = logging.getLogger(__name__)

BASE = "https://www.cargoreno.com"
LISTING = BASE + "/shows"
TZ = ZoneInfo("America/Los_Angeles")

VENUE = Venue(
    name="Cargo Concert Hall",
    lat=39.527962,
    lon=-119.81426,
    address="255 N Virginia St",
    city="Reno",
    state="NV",
)

DEFAULT_DOORS_HOUR = 20  # 8pm, Cargo's usual
# Minutes are optional: listings write both "Doors 8:00 PM" and "Doors 6 PM".
_CLOCK = r"(\d{1,2})(?::(\d{2}))?\s*([ap])\.?\s*m\.?"
_DOORS = re.compile(r"doors?[^.]{0,40}?" + _CLOCK, re.I)
_SHOW = re.compile(r"show[^.]{0,40}?" + _CLOCK, re.I)


class CargoRenoSource(Source):
    name = "cargo_reno"

    def __init__(self, *, max_detail_fetches: int = 60,
                 horizon_days: int = 120, **cfg: Any) -> None:
        super().__init__(**cfg)
        self.max_detail_fetches = max_detail_fetches
        self.horizon_days = horizon_days

    def fetch(self) -> Iterator[Event]:
        soup = BeautifulSoup(http_get(LISTING).text, "lxml")
        now = datetime.now(TZ)
        limit = now + timedelta(days=self.horizon_days)
        budget = Budget(self.max_detail_fetches)

        for card in soup.select("a.cr26-show-card[href]"):
            title_el = card.select_one(".cr26-show-title")
            date_el = card.select_one(".cr26-show-date")
            if title_el is None or date_el is None:
                continue
            title = title_el.get_text(" ", strip=True)
            try:
                day = datetime.strptime(date_el.get_text(strip=True), "%B %d, %Y")
            except ValueError:
                log.warning("cargo: unreadable date for %r", title)
                continue
            start = day.replace(hour=DEFAULT_DOORS_HOUR, tzinfo=TZ)
            if start > limit:
                continue
            url = urljoin(BASE, card["href"])
            html = cached_get(url, ttl_seconds=86400, budget=budget)
            text = self._text(html) if html else ""
            hm = self._door_time(text)
            if hm:
                start = start.replace(hour=hm[0], minute=hm[1])
            price = re.search(r"Price:[^|]{0,60}", text)
            pmin, pmax, free = parse_cost(price.group(0) if price else None)
            kind = card.select_one(".cr26-show-category")
            img = card.select_one("img")
            yield Event(
                source=self.name,
                source_id=card["href"].strip("/"),
                title=title,
                start_utc=start.astimezone(timezone.utc),
                venue=VENUE,
                category="nightlife" if kind and kind.get_text(strip=True) == "Dance"
                else classify(title, default="music"),
                description=self._description(html) if html else None,
                url=url,
                image_url=img.get("src") if img else None,
                price_min=pmin,
                price_max=pmax,
                is_free=free,
                start_is_estimated=hm is None,
            )

    @staticmethod
    def _text(html: str) -> str:
        """Visible text of the show page, without site navigation or footer."""
        text = BeautifulSoup(html, "lxml").get_text("|", strip=True)
        return text.split("Back to shows", 1)[-1].split("Contact / Box office", 1)[0]

    @classmethod
    def _door_time(cls, text: str) -> Optional[tuple[int, int]]:
        """Prefer doors, then show time."""
        for pattern in (_DOORS, _SHOW):
            m = pattern.search(text)
            if m:
                return cls._to_24h(m)
        return None

    @staticmethod
    def _to_24h(m: "re.Match[str]") -> tuple[int, int]:
        hour = int(m.group(1))
        minute = int(m.group(2) or 0)
        if hour == 12:
            hour = 0
        if m.group(3).lower() == "p":
            hour += 12
        return hour % 24, minute

    @staticmethod
    def _description(html: str) -> Optional[str]:
        soup = BeautifulSoup(html, "lxml")
        meta = (soup.find("meta", attrs={"property": "og:description"})
                or soup.find("meta", attrs={"name": "description"}))
        if meta and meta.get("content"):
            return re.sub(r"\s+", " ", meta["content"]).strip()[:600]
        return None
