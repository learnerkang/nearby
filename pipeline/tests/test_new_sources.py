"""Parsing rules for the venue calendars, each taken from a real page."""
import json
from datetime import datetime, timezone
from pathlib import Path

from nearby.sources.casinos import TZ, CrystalBaySource, PeppermillSource, clock, upcoming_date
from nearby.sources.tribe_events import TribeEventsSource
from nearby.sources.visit_reno_tahoe import VisitRenoTahoeSource
from nearby.venues import VenueBook, _same_street_side

BOOK = VenueBook(Path(__file__).parent.parent / "venues.yaml")


def at(month, day, year=2026):
    return datetime(year, month, day, tzinfo=TZ)


def test_clock_takes_the_start_not_the_end():
    assert clock("8pm - Midnight") == (20, 0)
    assert clock("Noon - 4pm") == (12, 0)
    assert clock("12:30 am") == (0, 30)
    assert clock("all night") is None


def test_peppermill_hours_differ_by_day():
    text = "See them live!\nDecember 24\n7pm - 11pm\nDecember 25 - 26\n8pm - Midnight\nOther Events"
    assert PeppermillSource.schedule(text, at(12, 24)) == (19, 0)
    assert PeppermillSource.schedule(text, at(12, 26)) == (20, 0)
    assert PeppermillSource.schedule(text, at(12, 27)) is None


def test_peppermill_range_across_new_year():
    text = "December 30 - January 2\n9pm - 1am"
    assert PeppermillSource.schedule(text, at(12, 31)) == (21, 0)
    assert PeppermillSource.schedule(text, at(1, 1, 2027)) == (21, 0)
    assert PeppermillSource.schedule(text, at(1, 3, 2027)) is None


def test_date_without_a_year_rolls_forward():
    assert upcoming_date(1, 13, at(12, 25)).year == 2027
    assert upcoming_date(12, 31, at(12, 25)).year == 2026


def test_crystal_bay_card():
    html = """<article class="ae-post-item"><a href="https://x/event/dogs/">Jan 13</a>
      <a href="https://x/event/dogs/">Dogs In A Pile</a><span>8:00 pm</span><span>21+</span>
      <a>Crown Room</a></article>"""
    [e] = CrystalBaySource(venues=BOOK).parse(html, at(12, 25))
    assert e.title == "Dogs In A Pile"
    assert e.start_utc == datetime(2027, 1, 14, 4, 0, tzinfo=timezone.utc)
    assert e.venue.name == "Crown Room at Crystal Bay Casino"
    assert not e.start_is_estimated


def test_visit_reno_tahoe_reads_the_embedded_list():
    data = '{"events":[{"slug":"a"},{"slug":"b"}],"x":1}'
    html = "".join(f"<script>self.__next_f.push([1,{json.dumps(part)}])</script>"
                   for part in (data[:20], data[20:]))  # split mid-value, as the site does
    assert [e["slug"] for e in VisitRenoTahoeSource.listing(html)] == ["a", "b"]


def test_noon_is_a_placeholder():
    noon = at(1, 9, 2027).replace(hour=12)
    start, guessed = VisitRenoTahoeSource.real_time(noon, "music")
    assert guessed and start.astimezone(TZ).hour == 20
    start, guessed = VisitRenoTahoeSource.real_time(noon, "food")
    assert guessed and start == noon
    assert VisitRenoTahoeSource.real_time(noon.replace(hour=18), "music")[1] is False


def test_notices_and_all_day_entries_are_not_events():
    src = TribeEventsSource(name="m", base_url="https://x", fallback_venue={
        "name": "M", "lat": 39.5, "lon": -119.8})
    row = {"id": 1, "title": "Storytime", "start_date": "2026-12-26 10:00:00",
           "utc_start_date": "2026-12-26 18:00:00", "utc_end_date": "2026-12-26 19:00:00", "venue": []}
    assert src._parse(row) is not None
    assert src._parse({**row, "title": "Christmas Day: Museum Closed"}) is None
    assert src._parse({**row, "start_date": "2026-12-26 00:00:00",
                       "utc_start_date": "2026-12-26 08:00:00",
                       "utc_end_date": "2026-12-27 07:59:59"}) is None


def test_venue_aliases_respect_the_city():
    assert BOOK.known("Grand Theatre at Grand Sierra Resort")["name"] == "Grand Sierra Resort"
    assert BOOK.known("Eldorado Casino", "Shreveport") is None
    assert BOOK.known("Cypress Hill Farm") is None  # one-word alias: whole name only


def test_geocoder_must_not_swap_east_for_west():
    assert not _same_street_side("555 E 4th St, Reno, NV", "555 WEST 4TH ST, RENO, NV, 89503")
    assert _same_street_side("2707 S Virginia St, Reno", "2707 SOUTH VIRGINIA ST, RENO")
    assert not _same_street_side("14 Main St, Reno", "140 MAIN ST, RENO")


def test_an_address_without_a_town_is_not_geocoded():
    assert BOOK.resolve("Somewhere", "12 Main St") is None
