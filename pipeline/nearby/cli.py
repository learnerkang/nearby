"""Run every configured source, dedupe, and write the snapshot.

Design rule: one broken source must never cost us the other three. Each
adapter runs inside its own try/except, and a run only fails outright if
*every* source failed - which is the case that means "our code is broken",
not "one venue redesigned their site".
"""
from __future__ import annotations

import argparse
import logging
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

import yaml

from . import state
from .dedupe import dedupe
from .models import Event
from .snapshot import build
from .sources.base import cache_dir
from .sources.cargo_reno import CargoRenoSource
from .sources.casinos import CrystalBaySource, GrandSierraSource, PeppermillSource
from .sources.localist import LocalistSource
from .sources.seatgeek import SeatGeekSource
from .sources.ticketmaster import TicketmasterSource
from .sources.tribe_events import TribeEventsSource
from .sources.visit_reno_tahoe import VisitRenoTahoeSource
from .venues import VenueBook

log = logging.getLogger("nearby")


SIMPLE = {
    "grand_sierra": GrandSierraSource,
    "peppermill": PeppermillSource,
    "crystal_bay": CrystalBaySource,
    "visit_reno_tahoe": VisitRenoTahoeSource,
}


def _build_source(spec: dict[str, Any], region: dict[str, Any], venues: VenueBook):
    """Return an instantiated source, or None if it cannot run."""
    kind = spec["type"]
    center = region["center"]
    common = {
        "lat": center["lat"],
        "lon": center["lon"],
        "radius_miles": region["radius_miles"],
        "horizon_days": region["horizon_days"],
    }

    if kind in ("ticketmaster", "seatgeek"):
        env = spec["api_key_env"]
        key = os.environ.get(env)
        if not key:
            log.warning("%s: %s is not set - skipping this source", spec["id"], env)
            return None
        if kind == "ticketmaster":
            return TicketmasterSource(api_key=key, **common)
        return SeatGeekSource(client_id=key, **common)

    if kind == "tribe_events":
        return TribeEventsSource(
            name=spec["id"],
            base_url=spec["base_url"],
            default_category=spec.get("default_category", "other"),
            fallback_venue=spec.get("fallback_venue"),
            venues=venues,
            horizon_days=region["horizon_days"],
            per_page=spec.get("per_page", 50),
        )

    if kind == "localist":
        return LocalistSource(name=spec["id"], base_url=spec["base_url"], venues=venues,
                              horizon_days=region["horizon_days"])

    if kind in SIMPLE:
        return SIMPLE[kind](venues=venues, horizon_days=region["horizon_days"])

    if kind == "cargo_reno":
        return CargoRenoSource(
            max_detail_fetches=spec.get("max_detail_fetches", 60),
            horizon_days=spec.get("horizon_days", 120),
        )

    log.error("%s: unknown source type %r", spec["id"], kind)
    return None


def run(config_path: Path, out_dir: Path | None = None) -> int:
    cfg = yaml.safe_load(config_path.read_text(encoding="utf-8"))
    region = cfg["region"]
    specs = [s for s in cfg["sources"] if s.get("enabled", True)]

    venues = VenueBook(config_path.parent / "venues.yaml", cache_dir())
    # Sources are different sites, so they can run side by side. Requests to
    # any one site are still spaced out by the shared rate limiter.
    with ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(lambda s: _collect(s, region, venues), specs))
    venues.save()

    collected: list[Event] = [e for r in results for e in r.events]
    report = [(r.id, r.status, len(r.events), r.seconds) for r in results]
    for e in collected:
        venues.snap(e.venue)

    attempted = [r for r in results if r.status != "skipped"]
    if attempted and all(r.failed for r in attempted):
        log.error("every source failed - refusing to publish")
        _print_report(report, 0, None)
        return 1

    merged = dedupe(collected)
    target = out_dir or (config_path.parent / cfg["output"]["dir"])
    stats = build(
        merged,
        center=(region["center"]["lat"], region["center"]["lon"]),
        radius_miles=region["radius_miles"],
        horizon_days=region["horizon_days"],
        out_dir=target.resolve(),
        region_name=region["name"],
    )
    state.write_health(target.resolve(), results)
    _print_report(report, len(collected), stats, merged=len(merged))
    return 0


def _collect(spec: dict[str, Any], region: dict[str, Any], venues: VenueBook) -> state.Result:
    """Run one source. On a failure or a suspicious zero, fall back to its last
    good result, so a site having a bad five minutes does not empty the map."""
    sid = spec["id"]
    started = time.monotonic()
    try:
        source = _build_source(spec, region, venues)
        if source is None:
            return state.Result(sid, "skipped")
        saved = state.load(sid)
        wait = spec.get("refresh_minutes", 0)
        if saved and wait and saved.age_minutes < wait:
            return state.Result(sid, "ok", saved.events, fetched_at=saved.at)
        events = list(source.fetch())
        if events or spec.get("may_be_empty"):
            state.save(sid, events)
            return state.Result(sid, "ok", events, time.monotonic() - started, time.time())
        problem = "EMPTY"
        log.error("%s: returned no events - the site has probably changed", sid)
    except Exception as exc:  # noqa: BLE001 - isolate one bad source
        problem = f"FAILED: {exc}"
        log.exception("%s: failed", sid)
    saved = state.load(sid)
    keep = saved if saved and saved.age_minutes < state.KEEP_MINUTES else None
    return state.Result(sid, problem, keep.events if keep else [],
                        time.monotonic() - started, keep.at if keep else None, failed=True)


def _print_report(report, raw_count: int, stats, merged: int | None = None) -> None:
    width = max((len(r[0]) for r in report), default=10)
    print("\n  source" + " " * (width - 4) + "events   time   status")
    print("  " + "-" * (width + 34))
    for name, status, count, secs in report:
        short = status if len(status) < 40 else status[:37] + "..."
        print(f"  {name:<{width}}  {count:>5}  {secs:>5.1f}s   {short}")
    if merged is not None:
        print(f"\n  raw {raw_count} -> deduped {merged} "
              f"({raw_count - merged} duplicates collapsed)")
    if stats:
        print(f"  published {stats['count']} events within "
              f"{stats.get('farthest_miles')} mi | "
              f"{stats['bytes'] / 1024:.0f} KB raw, "
              f"{stats['gz_bytes'] / 1024:.0f} KB gzipped")
        print(f"  etag {stats['etag']}  generated {stats['generated_at']}")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="nearby", description=__doc__)
    ap.add_argument("--config", type=Path, default=Path(__file__).parent.parent / "config.yaml")
    ap.add_argument("--out", type=Path, default=None, help="override output dir")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(levelname)-7s %(name)s: %(message)s",
    )
    return run(args.config, args.out)


if __name__ == "__main__":
    sys.exit(main())
