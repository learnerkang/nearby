"""A source that breaks must keep its events on the map and be reported."""
import json
from datetime import datetime, timedelta, timezone

import pytest

from nearby import cli, state
from nearby.dedupe import dedupe
from nearby.models import Event, Venue
from nearby.snapshot import build


def make(source="s", title="Styx", hours=48, venue="Nugget Casino Resort", **kw):
    when = datetime.now(timezone.utc).replace(hour=20, minute=0, second=0, microsecond=0)
    return Event(source=source, source_id=title, title=title, start_utc=when + timedelta(hours=hours),
                 venue=Venue(name=venue, lat=39.5335, lon=-119.7582), **kw)


@pytest.fixture
def run(tmp_path, monkeypatch):
    monkeypatch.setattr(state, "cache_dir", lambda: tmp_path)

    def go(fetch, **spec):
        monkeypatch.setattr(cli, "_build_source", lambda *a: type("S", (), {"fetch": staticmethod(fetch)}))
        return cli._collect({"id": "s", **spec}, {}, None)
    return go


def boom():
    raise RuntimeError("GET failed: https://api.example/?apikey=SECRET")


def test_failure_and_silent_empty_keep_the_last_good_events(run):
    assert run(lambda: [make()]).status == "ok"
    for fetch, status in ((boom, "FAILED"), (lambda: [], "EMPTY")):
        r = run(fetch)
        assert r.failed and r.status.startswith(status)
        assert [e.title for e in r.events] == ["Styx"]


def test_old_results_are_not_kept_forever(run, monkeypatch):
    run(lambda: [make()])
    monkeypatch.setattr(state, "KEEP_MINUTES", -1)
    assert run(boom).events == []


def test_empty_is_fine_when_the_source_says_so(run):
    assert not run(lambda: [], may_be_empty=True).failed


def test_refresh_interval_reuses_the_saved_result(run):
    run(lambda: [make()])
    assert run(boom, refresh_minutes=30).status == "ok"


def test_health_report_never_leaks_a_key(run, tmp_path):
    state.write_health(tmp_path, [run(boom)])
    text = (tmp_path / "health.json").read_text()
    assert "SECRET" not in text and json.loads(text)["ok"] is False


def test_event_survives_a_round_trip():
    e = make(is_free=True, price_min=0.0, end_utc=datetime.now(timezone.utc) + timedelta(hours=60))
    assert Event.from_json(json.loads(json.dumps(e.to_json()))) == e


def test_unchanged_events_keep_the_same_etag(tmp_path):
    e = make()
    tags = {build([e], center=(39.5, -119.8), radius_miles=100, horizon_days=90,
                  out_dir=tmp_path, region_name="R")["etag"] for _ in range(2)}
    assert len(tags) == 1


def test_a_guessed_time_yields_to_a_real_one():
    real = make("edible_reno_tahoe", hours=46, venue="Nugget Event Center")
    guess = make("visit_reno_tahoe", start_is_estimated=True)
    [e] = dedupe([real, guess])
    assert e.start_utc == real.start_utc and not e.start_is_estimated
