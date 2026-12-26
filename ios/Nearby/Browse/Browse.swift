import CoreLocation
import Foundation

/// The slice of time being browsed.
enum BrowseWhen: String, CaseIterable, Identifiable, Sendable {
    case today, tomorrow, weekend, week, all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .weekend: "Weekend"
        case .week: "7 days"
        case .all: "All"
        }
    }

    /// "Nothing on ..."
    var phrase: String {
        switch self {
        case .today: "today"
        case .tomorrow: "tomorrow"
        case .weekend: "this weekend"
        case .week: "in the next 7 days"
        case .all: "right now"
        }
    }

    func interval(now: Date, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today) ?? today
        }
        switch self {
        case .today: return DateInterval(start: today, end: day(1))
        case .tomorrow: return DateInterval(start: day(1), end: day(2))
        case .week: return DateInterval(start: today, end: day(7))
        case .all: return DateInterval(start: today, end: .distantFuture)
        case .weekend:
            // Friday 5pm to Sunday midnight; on the weekend itself, this one.
            // Weekdays count from Sunday = 1.
            let weekday = calendar.component(.weekday, from: now)
            let toFriday = weekday == 7 ? -1 : weekday == 1 ? -2 : 6 - weekday
            let friday = day(toFriday)
            let evening = calendar.date(byAdding: .hour, value: 17, to: friday) ?? friday
            return DateInterval(start: evening, end: day(toFriday + 3))
        }
    }
}

/// What the list and map are both showing, so switching tabs keeps your place.
@MainActor
final class BrowseFilter: ObservableObject {
    @Published var when: BrowseWhen = .today
    @Published var category: EventCategory?
}

/// One row: an event plus how many later dates it has. A magic show with 48
/// nights is one thing to decide about, not 48.
struct Listing: Identifiable, Hashable, Sendable {
    let event: Event
    let laterDates: Int

    var id: String { event.id }
}

struct ListingSection: Identifiable, Sendable {
    let title: String
    let listings: [Listing]

    var id: String { title }
}

/// Everything at one map spot.
struct VenueGroup: Identifiable, Sendable {
    let id: String
    let name: String
    let coordinate: CLLocationCoordinate2D
    let listings: [Listing]
}

/// Venues too close together to tap separately at the current zoom.
struct VenueCluster: Identifiable, Sendable {
    let venues: [VenueGroup]

    var id: String { venues.map(\.id).joined(separator: "|") }
    var listings: [Listing] { venues.flatMap(\.listings) }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: venues.map(\.coordinate.latitude).reduce(0, +) / Double(venues.count),
            longitude: venues.map(\.coordinate.longitude).reduce(0, +) / Double(venues.count)
        )
    }
}

/// Turns the flat snapshot into what the screens show. Pure functions, so the
/// rules can be tested without launching anything.
enum Browse {
    /// Sources place one complex a few hundred metres apart. The pipeline uses
    /// the same distance to match events.
    static let samePlace: CLLocationDistance = 500

    /// Where distances are measured from. Nil when there is no fix, or when
    /// the user is outside the region and everything would be "too far".
    static func origin(for location: CLLocation?) -> CLLocation? {
        guard let location else { return nil }
        let centre = CLLocation(latitude: AppConfig.fallbackCenter.latitude,
                                longitude: AppConfig.fallbackCenter.longitude)
        return location.distance(from: centre) <= AppConfig.regionRadius ? location : nil
    }

    // MARK: Repeats

    private static func titleKey(_ title: String) -> String {
        title.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func distance(_ a: Event, _ b: Event) -> CLLocationDistance {
        a.distance(from: CLLocation(latitude: b.venue.lat, longitude: b.venue.lon))
    }

    /// Group the dates of the same show at the same place, each in date order.
    static func series(_ events: [Event]) -> [[Event]] {
        var byTitle: [String: [[Event]]] = [:]
        for event in events.sorted(by: { $0.start < $1.start }) {
            var groups = byTitle[titleKey(event.title)] ?? []
            if let i = groups.firstIndex(where: { distance($0[0], event) <= samePlace }) {
                groups[i].append(event)
            } else {
                groups.append([event])
            }
            byTitle[titleKey(event.title)] = groups
        }
        return byTitle.values.flatMap { $0 }.map(droppingCoveredRuns)
    }

    /// One calendar lists a run, another lists its nights. The nights say more.
    private static func droppingCoveredRuns(_ dates: [Event]) -> [Event] {
        dates.filter { run in
            guard run.isRun, let end = run.end else { return true }
            return !dates.contains { !$0.isRun && $0.start >= run.start && $0.start <= end }
        }
    }

    static func otherDates(of event: Event, in events: [Event], now: Date = .now) -> [Event] {
        let upcoming = events.filter { !$0.isOver(asOf: now) }
        let dates = series(upcoming).first { group in
            titleKey(group[0].title) == titleKey(event.title) && distance(group[0], event) <= samePlace
        }
        return (dates ?? []).filter { $0.id != event.id }
    }

    // MARK: List

    static func isOn(_ event: Event, during interval: DateInterval, now: Date) -> Bool {
        if event.isOver(asOf: now) { return false }
        if event.start >= interval.start && event.start < interval.end { return true }
        // Began earlier: a late show running past midnight, or a run.
        guard event.start < interval.start else { return false }
        if event.isRun { return event.endOrAssumed > interval.start }
        return event.isHappeningNow(asOf: now) && interval.contains(now)
    }

    /// One listing per show: its first date in the interval.
    static func listings(_ events: [Event], when: BrowseWhen, now: Date,
                         calendar: Calendar = .current) -> [Listing] {
        let interval = when.interval(now: now, calendar: calendar)
        return series(events.filter { !$0.isOver(asOf: now) })
            .compactMap { dates in
                guard let i = dates.firstIndex(where: { isOn($0, during: interval, now: now) })
                else { return nil }
                return Listing(event: dates[i], laterDates: dates.count - i - 1)
            }
            .sorted { ($0.event.start, $0.event.title) < ($1.event.start, $1.event.title) }
    }

    static func sections(_ listings: [Listing], now: Date,
                         calendar: Calendar = .current) -> [ListingSection] {
        var onNow: [Listing] = [], running: [Listing] = []
        var days: [(date: Date, listings: [Listing])] = []

        for listing in listings {
            let event = listing.event
            if event.isHappeningNow(asOf: now) {
                onNow.append(listing)
            } else if event.start < now {
                running.append(listing)
            } else {
                let day = calendar.startOfDay(for: event.start)
                if days.last?.date == day {
                    days[days.count - 1].listings.append(listing)
                } else {
                    days.append((day, [listing]))
                }
            }
        }

        var sections: [ListingSection] = []
        if !onNow.isEmpty { sections.append(ListingSection(title: "On now", listings: onNow)) }
        sections += days.map {
            ListingSection(title: Formatters.dayHeading($0.date, now: now, calendar: calendar),
                           listings: $0.listings)
        }
        if !running.isEmpty {
            sections.append(ListingSection(title: "Running for a while", listings: running))
        }
        return sections
    }

    /// Every word must appear somewhere in the title, place or line-up.
    static func search(_ events: [Event], for query: String, now: Date) -> [Listing] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        let matches = events.filter { event in
            let text = ([event.title, event.venue.name, event.venue.city ?? "", event.category.label]
                        + event.performers).joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        return listings(matches, when: .all, now: now)
    }

    // MARK: Map

    static func venues(_ listings: [Listing]) -> [VenueGroup] {
        // Four decimals is about 10 metres: the same building.
        Dictionary(grouping: listings) { listing in
            String(format: "%.4f,%.4f", listing.event.venue.lat, listing.event.venue.lon)
        }
        .map { key, listings in
            VenueGroup(id: key, name: commonestName(in: listings),
                       coordinate: listings[0].event.coordinate, listings: listings)
        }
        .sorted { $0.id < $1.id }
    }

    /// Rooms in one resort share a spot; use the name most of them go by.
    private static func commonestName(in listings: [Listing]) -> String {
        let counts = Dictionary(grouping: listings, by: \.event.venue.name).mapValues(\.count)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
    }

    static func clusters(_ venues: [VenueGroup], within metres: CLLocationDistance) -> [VenueCluster] {
        var groups: [[VenueGroup]] = []
        for venue in venues {
            let here = CLLocation(latitude: venue.coordinate.latitude,
                                  longitude: venue.coordinate.longitude)
            if let i = groups.firstIndex(where: { group in
                CLLocation(latitude: group[0].coordinate.latitude,
                           longitude: group[0].coordinate.longitude).distance(from: here) <= metres
            }) {
                groups[i].append(venue)
            } else {
                groups.append([venue])
            }
        }
        return groups.map(VenueCluster.init)
    }
}
