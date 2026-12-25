"""Each source's last good result, and a public health report.

A refresh every few minutes will regularly catch some site mid-outage. Keeping
the last good result means its events stay on the map, and health.json says
which sources are stale so a breakage is noticed rather than looking like a
quiet week.
"""
from __future__ import annotations

import json
import logging
import time
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

from .models import Event
from .sources.base import cache_dir

log = logging.getLogger(__name__)
KEEP_MINUTES = 48 * 60


@dataclass
class Result:
    id: str
    status: str
    events: list[Event] = field(default_factory=list)
    seconds: float = 0.0
    fetched_at: Optional[float] = None
    failed: bool = False


@dataclass
class Saved:
    at: float
    events: list[Event]

    @property
    def age_minutes(self) -> float:
        return (time.time() - self.at) / 60


def _path(sid: str) -> Path:
    return cache_dir() / "last_good" / f"{sid}.json"


def save(sid: str, events: list[Event]) -> None:
    path = _path(sid)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"at": time.time(), "events": [e.to_json() for e in events]}),
                    encoding="utf-8")


def load(sid: str) -> Optional[Saved]:
    path = _path(sid)
    if not path.exists():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return Saved(data["at"], [Event.from_json(e) for e in data["events"]])
    except (ValueError, KeyError, TypeError) as exc:
        log.warning("%s: saved result is unreadable: %s", sid, exc)
        return None


def _iso(t: Optional[float]) -> Optional[str]:
    return datetime.fromtimestamp(t, timezone.utc).isoformat(timespec="seconds") if t else None


def write_health(out_dir: Path, results: list[Result]) -> None:
    # Error text can contain a request URL, and those carry API keys. Publish
    # only the kind of failure; the detail stays in the build log.
    rows = [{"id": r.id, "status": r.status.split(":")[0], "events": len(r.events),
             "fetched_at": _iso(r.fetched_at)} for r in results]
    (out_dir / "health.json").write_text(json.dumps(
        {"checked_at": _iso(time.time()), "ok": not any(r.failed for r in results),
         "sources": rows}, indent=2), encoding="utf-8")
