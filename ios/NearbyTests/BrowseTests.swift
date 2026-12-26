import CoreLocation
import XCTest
@testable import Nearby

final class BrowseTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()

    /// "2026-12-25 18:00" in Reno.
    private func at(_ text: String) -> Date {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: text)!
    }

    private func event(_ title: String, _ start: String, to end: String? = nil,
                       venue: String = "Hall", lat: Double = 39.53, lon: Double = -119.81,
                       category: String = "music") throws -> Event {
        let iso = ISO8601DateFormatter()
        var json: [String: Any] = [
            "id": "\(title)|\(start)|\(lat)", "title": title, "category": category,
            "start": iso.string(from: at(start)),
            "venue": ["name": venue, "lat": lat, "lon": lon]
        ]
        if let end { json["end"] = iso.string(from: at(end)) }
        return try JSONDecoder.nearby().decode(
            Event.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func titles(_ listings: [Listing]) -> [String] { listings.map(\.event.title) }

    // MARK: Runs

    func testARunIsNotOnNowAllDayLong() throws {
        let run = try event("Magique", "2026-12-05 12:00", to: "2026-12-31 12:00")
        XCTAssertTrue(run.isRun)
        XCTAssertFalse(run.isHappeningNow(asOf: at("2026-12-25 04:00")))
        XCTAssertFalse(run.isActive(within: 6 * 3600, asOf: at("2026-12-25 04:00")))
        XCTAssertTrue(run.isActive(within: 6 * 3600, asOf: at("2026-12-05 10:00")))
        XCTAssertFalse(run.isOver(asOf: at("2026-12-25 04:00")))
    }

    func testARunIsListedOnDaysItCoversUnderItsOwnHeading() throws {
        let run = try event("Magique", "2026-12-05 12:00", to: "2026-12-31 12:00")
        let now = at("2026-12-25 18:00")
        let listings = Browse.listings([run], when: .tomorrow, now: now, calendar: calendar)
        XCTAssertEqual(titles(listings), ["Magique"])
        XCTAssertEqual(Browse.sections(listings, now: now, calendar: calendar).map(\.title),
                       ["Running for a while"])
    }

    func testNightlyDatesReplaceTheRunThatCoversThem() throws {
        let events = [
            try event("Cowboy Christmas", "2026-12-18 12:00", to: "2026-12-30 23:00"),
            try event("Cowboy Christmas", "2026-12-25 19:00"),
            try event("Cowboy Christmas", "2026-12-26 19:00")
        ]
        let listings = Browse.listings(events, when: .today, now: at("2026-12-25 16:00"), calendar: calendar)
        XCTAssertEqual(listings.count, 1)
        XCTAssertEqual(listings[0].event.start, at("2026-12-25 19:00"))
        XCTAssertEqual(listings[0].laterDates, 1)
    }

    // MARK: Repeats

    func testRepeatsBecomeOneListing() throws {
        let events = try (25...30).map { try event("Alex Ramon Magic", "2026-12-\($0) 19:30") }
        let listings = Browse.listings(events, when: .all, now: at("2026-12-25 16:00"), calendar: calendar)
        XCTAssertEqual(listings.count, 1)
        XCTAssertEqual(listings[0].laterDates, 5)
    }

    func testSameTitleInAnotherTownStaysSeparate() throws {
        let events = [
            try event("Karaoke", "2026-12-25 21:00"),
            try event("Karaoke", "2026-12-25 21:00", lat: 38.96, lon: -119.94)
        ]
        XCTAssertEqual(Browse.series(events).count, 2)
    }

    func testOtherDatesLeavesOutTheOneBeingViewed() throws {
        let events = try (25...27).map { try event("Magic!", "2026-12-\($0) 19:30") }
        let others = Browse.otherDates(of: events[1], in: events, now: at("2026-12-25 16:00"))
        XCTAssertEqual(others.map(\.id), [events[0].id, events[2].id])
    }

    // MARK: When

    func testWeekendRunsFridayEveningToSundayNight() {
        for now in ["2026-12-21 09:00", "2026-12-25 23:00", "2026-12-26 12:00", "2026-12-27 20:00"] {
            let interval = BrowseWhen.weekend.interval(now: at(now), calendar: calendar)
            XCTAssertEqual(interval.start, at("2026-12-25 17:00"), now)
            XCTAssertEqual(interval.end, at("2026-12-28 00:00"), now)
        }
    }

    func testTodayDropsWhatIsOverAndKeepsLastNightsLateShow() throws {
        let events = [
            try event("Finished", "2026-12-26 00:05", to: "2026-12-26 00:20"),
            try event("Late", "2026-12-25 22:00", to: "2026-12-26 02:00"),
            try event("Tonight", "2026-12-26 20:00"),
            try event("Next day", "2026-12-27 20:00")
        ]
        let now = at("2026-12-26 00:30")
        let listings = Browse.listings(events, when: .today, now: now, calendar: calendar)
        XCTAssertEqual(titles(listings), ["Late", "Tonight"])
        XCTAssertEqual(Browse.sections(listings, now: now, calendar: calendar).map(\.title),
                       ["On now", "Today"])
    }

    // MARK: Search

    func testSearchNeedsEveryWordButInAnyField() throws {
        let events = [
            try event("Laugh Factory", "2026-12-26 19:30", venue: "Silver Legacy"),
            try event("Laugh Night", "2026-12-26 19:30", venue: "Elsewhere")
        ]
        let now = at("2026-12-25 16:00")
        XCTAssertEqual(titles(Browse.search(events, for: "legacy laugh", now: now)), ["Laugh Factory"])
        XCTAssertEqual(Browse.search(events, for: "  ", now: now).count, 0)
    }

    // MARK: Map

    func testEventsAtOneVenueShareAPin() throws {
        let events = [
            try event("A", "2026-12-25 19:00", venue: "Harrah's"),
            try event("B", "2026-12-25 20:00", venue: "Harrah's"),
            try event("C", "2026-12-25 21:00", venue: "Cabaret at Harrah's"),
            try event("D", "2026-12-25 21:00", venue: "Far", lat: 38.96, lon: -119.94)
        ]
        let venues = Browse.venues(Browse.listings(events, when: .today,
                                                   now: at("2026-12-25 16:00"), calendar: calendar))
        XCTAssertEqual(venues.map(\.listings.count).sorted(), [1, 3])
        XCTAssertTrue(venues.contains { $0.name == "Harrah's" })
        XCTAssertEqual(Browse.clusters(venues, within: 1_000).count, 2)
        XCTAssertEqual(Browse.clusters(venues, within: 100_000).count, 1)
    }

    func testDistancesAreOnlyMeasuredFromInsideTheRegion() {
        XCTAssertNotNil(Browse.origin(for: CLLocation(latitude: 38.96, longitude: -119.94)))
        XCTAssertNil(Browse.origin(for: CLLocation(latitude: 37.33, longitude: -122.03)))
    }
}
