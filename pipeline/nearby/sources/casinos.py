"""Casino resorts that publish their own calendars: Grand Sierra, Peppermill
and Crystal Bay. Each has a single listing page, so a refresh costs one
request plus any new detail pages."""
from __future__ import annotations

import json
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Iterator, Optional
from urllib.parse import urljoin, urlparse
from zoneinfo import ZoneInfo

from bs4 import BeautifulSoup

from ..models import Event
from .base import Budget, Source, cached_get, classify, http_get

log = logging.getLogger(__name__)
TZ = ZoneInfo("America/Los_Angeles")
MONTHS = {m: i for i, m in enumerate(
    "jan feb mar apr may jun jul aug sep oct nov dec".split(), start=1)}


def upcoming_date(month: int, day: int, today: datetime) -> datetime:
    """A month and day with no year means the next time that date comes round."""
    for year in (today.year, today.year + 1):
        try:
            d = datetime(year, month, day, tzinfo=TZ)
        except ValueError:
            continue
        if d.date() >= (today - timedelta(days=2)).date():
            return d
    raise ValueError(f"no such date: {month}/{day}")


def clock(text: str) -> Optional[tuple[int, int]]:
    """The first time mentioned: "8pm - Midnight" starts at 8pm."""
    m = re.search(r"\b(?:(midnight)|(noon)|(\d{1,2})(?::(\d{2}))?\s*([ap])\.?m)", text, re.I)
    if not m:
        return None
    if m[1] or m[2]:
        return (0, 0) if m[1] else (12, 0)
    return int(m[3]) % 12 + (12 if m[5].lower() == "p" else 0), int(m[4] or 0)


class _Casino(Source):
    def __init__(self, *, venues, horizon_days: int = 90,
                 max_detail_fetches: int = 40, **cfg: Any) -> None:
        super().__init__(**cfg)
        self.venues = venues
        self.horizon_days = horizon_days
        self.max_detail_fetches = max_detail_fetches


class GrandSierraSource(_Casino):
    name = "grand_sierra"
    LISTING = "https://www.grandsierraresort.com/entertainment/concerts-and-shows"

    @staticmethod
    def json_ld(html: str) -> list[dict[str, Any]]:
        out = []
        for tag in BeautifulSoup(html, "lxml").select('script[type="application/ld+json"]'):
            try:
                out.append(json.loads(tag.string or "", strict=False))
            except ValueError:
                continue
        return [o for o in out if isinstance(o, dict)]

    def fetch(self) -> Iterator[Event]:
        budget = Budget(self.max_detail_fetches)
        now = datetime.now(timezone.utc)
        limit = now + timedelta(days=self.horizon_days)
        venue = self.venues.resolve("Grand Sierra Resort")
        items = [i for o in self.json_ld(http_get(self.LISTING).text)
                 if o.get("@type") == "ItemList" for i in o.get("itemListElement") or []]
        for item in items:
            url, iso = item.get("url"), item.get("startDate")
            if not url or not iso:
                continue
            start = datetime.fromisoformat(iso)
            if start > limit:
                continue
            url = url.replace("https://grandsierra", "https://www.grandsierra")
            html = cached_get(url, ttl_seconds=86400, budget=budget)
            if html is None:
                continue
            detail = next((o for o in self.json_ld(html) if o.get("@type") == "Event"), {})
            heading = BeautifulSoup(html, "lxml").find("h1")
            title = detail.get("name") or (heading.get_text(" ", strip=True) if heading else None)
            if not title:
                continue
            end = None
            if detail.get("endDate"):
                try:
                    end = datetime.fromisoformat(detail["endDate"])
                except ValueError:
                    pass
            path = urlparse(url).path
            default = ("nightlife" if "/nightlife/" in path else
                       "sports" if "/sports-viewing/" in path else "music")
            text = " ".join((detail.get("description") or "").split())[:600] or None
            yield Event(
                source=self.name, source_id=f"{path}:{start.date().isoformat()}",
                title=title, start_utc=start.astimezone(timezone.utc),
                end_utc=end.astimezone(timezone.utc) if end and end > start else None,
                venue=venue, category=classify(title, weak=[text], default=default),
                description=text, url=url,
            )


class PeppermillSource(_Casino):
    name = "peppermill"
    LISTING = "https://www.peppermillreno.com/calendar/"
    # The calendar mixes shows with player promotions. Only these are events.
    KEEP = {"Terrace Lounge": "music", "Reno Events": "community", "Dining Events": "food"}
    _MONTH = r"(January|February|March|April|May|June|July|August|September|October|November|December)"

    @classmethod
    def schedule(cls, text: str, day: datetime) -> Optional[tuple[int, int]]:
        """Find the hours for one day in 'December 25 - 26 / 8pm - Midnight'."""
        pattern = cls._MONTH + r"\s+(\d{1,2})(?:\s*[-\u2013]\s*(?:" + cls._MONTH + r"\s+)?(\d{1,2}))?"
        marks = list(re.finditer(pattern, text))
        for i, m in enumerate(marks):
            first = (MONTHS[m[1][:3].lower()], int(m[2]))
            last = (MONTHS[(m[3] or m[1])[:3].lower()], int(m[4] or m[2]))
            here = (day.month, day.day)
            inside = first <= here <= last if first <= last else (here >= first or here <= last)
            if inside:
                until = marks[i + 1].start() if i + 1 < len(marks) else m.end() + 60
                return clock(text[m.end():until])
        return None

    def fetch(self) -> Iterator[Event]:
        budget = Budget(self.max_detail_fetches)
        soup = BeautifulSoup(http_get(self.LISTING).text, "lxml")
        seen: set[tuple[str, str]] = set()
        for cell in soup.select("td.calendar-day[data-date]"):
            day = datetime.fromisoformat(cell["data-date"]).replace(tzinfo=TZ)
            for box in cell.select(".event[data-id]"):
                cats = json.loads(box.get("data-cats") or "[]")
                kind = next((self.KEEP[c] for c in cats if c in self.KEEP), None)
                link = box.select_one("a[data-title]")
                if kind is None or link is None or (box["data-id"], cell["data-date"]) in seen:
                    continue
                seen.add((box["data-id"], cell["data-date"]))
                url = urljoin(self.LISTING, link["href"])
                html = cached_get(url, ttl_seconds=86400, budget=budget)
                hours = None
                if html:
                    page = BeautifulSoup(html, "lxml")
                    hours = self.schedule((page.find("main") or page).get_text("\n", strip=True), day)
                hour, minute = hours or (20, 0)
                blurb = BeautifulSoup(link.get("data-body") or "", "lxml").get_text(" ", strip=True)
                blurb = re.sub(r"\s*\.\.\.\s*--\s*Read More$", "...", blurb)
                room = "Terrace Lounge at Peppermill Reno" if "Terrace Lounge" in cats else "Peppermill Reno"
                yield Event(
                    source=self.name, source_id=f"{box['data-id']}:{cell['data-date']}",
                    title=link["data-title"],
                    start_utc=day.replace(hour=hour, minute=minute).astimezone(timezone.utc),
                    venue=self.venues.resolve(room), category=kind,
                    description=blurb[:600] or None, url=url, start_is_estimated=hours is None,
                )


class CrystalBaySource(_Casino):
    name = "crystal_bay"
    LISTING = "https://www.crystalbaycasino.com/entertainment/events/"

    def fetch(self) -> Iterator[Event]:
        yield from self.parse(http_get(self.LISTING).text, datetime.now(TZ))

    def parse(self, html: str, today: datetime) -> Iterator[Event]:
        for card in BeautifulSoup(html, "lxml").select("article.ae-post-item"):
            texts = [t for t in card.stripped_strings]
            when = re.fullmatch(r"([A-Z][a-z]{2}) (\d{1,2})", texts[0]) if texts else None
            link = card.select_one('a[href*="/event/"]')
            if not when or link is None or len(texts) < 2:
                continue
            day = upcoming_date(MONTHS[when[1].lower()], int(when[2]), today)
            hours = next((c for c in map(clock, texts[2:]) if c), None)
            hour, minute = hours or (20, 0)
            room = next((t for t in texts[2:] if t.endswith(" Room")), None)
            yield Event(
                source=self.name, source_id=f"{link['href']}:{day.date().isoformat()}",
                title=texts[1],
                start_utc=day.replace(hour=hour, minute=minute).astimezone(timezone.utc),
                venue=self.venues.resolve(f"{room} at Crystal Bay Casino" if room else "Crystal Bay Casino"),
                category=classify(texts[1], default="music"), url=link["href"],
                start_is_estimated=hours is None,
            )
