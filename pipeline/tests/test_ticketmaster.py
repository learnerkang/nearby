from nearby.dedupe import dedupe
from nearby.sources import ticketmaster


def _raw(name, venue="Grand Theatre", url="https://example.com/show", widths=(200, 1136, 2048)):
    return {
        "id": url, "name": name, "url": url,
        "dates": {"start": {"dateTime": "2027-01-08T03:00:00Z"}},
        "images": [{"url": f"https://example.com/{w}.jpg", "width": w} for w in widths],
        "_embedded": {"venues": [{"name": venue,
                                  "location": {"latitude": "39.52", "longitude": "-119.78"}}]},
    }


def _fetch(monkeypatch, *raws):
    class Reply:
        def json(self):
            return {"_embedded": {"events": list(raws)}, "page": {"totalPages": 1}}

    monkeypatch.setattr(ticketmaster, "http_get", lambda *a, **k: Reply())
    source = ticketmaster.TicketmasterSource(api_key="test", lat=39.53, lon=-119.81)
    return list(source.fetch())


def test_real_listing_wins_over_its_hotel_package(monkeypatch):
    events = _fetch(monkeypatch,
                    _raw("Styx | Official Nugget Ticket + Hotel Packages", url="https://example.com/rooms"),
                    _raw("Styx"))
    merged = dedupe(events)
    assert [(e.title, e.url) for e in merged] == [("Styx", "https://example.com/show")]


def test_a_package_for_no_show_in_particular_is_dropped(monkeypatch):
    assert _fetch(monkeypatch, _raw("South Shore Room | Official Caesars Ticket + Hotel Packages",
                                    venue="South Shore Room at Harrah's")) == []


def test_picks_an_image_sized_for_a_phone(monkeypatch):
    assert _fetch(monkeypatch, _raw("Styx"))[0].image_url.endswith("1136.jpg")
    small = _fetch(monkeypatch, _raw("Styx", widths=(100, 640)))[0]
    assert small.image_url.endswith("640.jpg")
