import Foundation

enum Formatters {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f
    }()

    private static let dayMonthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMM")
        return f
    }()

    private static let fullDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        return f
    }()

    /// A leading "~" marks a time the pipeline inferred from the venue's usual
    /// door time rather than one the source actually published.
    static func time(_ date: Date, estimated: Bool = false) -> String {
        (estimated ? "~" : "") + timeFormatter.string(from: date)
    }

    /// "Tonight", "Tomorrow", "Sat" or "Sat 14 Feb" depending on how far out.
    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        if days == 0 {
            let hour = calendar.component(.hour, from: date)
            return hour >= 17 ? "Tonight" : "Today"
        }
        if days == 1 { return "Tomorrow" }
        return (2..<7).contains(days) ? weekdayFormatter.string(from: date)
                                      : dayMonthFormatter.string(from: date)
    }

    /// Section heading: "Today", "Tomorrow" or "Saturday, January 2".
    static func dayHeading(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let next = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: next) { return "Tomorrow" }
        return fullDateFormatter.string(from: date)
    }

    static func fullDate(_ date: Date) -> String { fullDateFormatter.string(from: date) }

    /// When it is on, for a row: "7:30 PM", "Until 9:30 PM", "Through Dec 31".
    static func when(_ event: Event, now: Date = .now, showsDay: Bool = false) -> String {
        if event.isRun, let end = event.end {
            return event.start > now
                ? "\(shortDateFormatter.string(from: event.start)) – \(shortDateFormatter.string(from: end))"
                : "Through \(shortDateFormatter.string(from: end))"
        }
        if event.isHappeningNow(asOf: now) {
            guard let end = event.end else { return "Started \(time(event.start, estimated: event.startIsEstimated))" }
            return "Until \(time(end))"
        }
        let start = time(event.start, estimated: event.startIsEstimated)
        return showsDay ? "\(day(event.start, now: now)), \(start)" : start
    }

    /// The hours on the detail screen: "7:30 PM – 9:30 PM".
    static func hours(_ event: Event) -> String {
        let start = time(event.start, estimated: event.startIsEstimated)
        guard let end = event.end, end > event.start, !event.isRun else { return start }
        return "\(start) – \(time(end))"
    }

    /// Distances are for deciding "can I get there", so precision below a
    /// tenth of a mile is noise.
    static func distance(_ metres: Double) -> String {
        let miles = metres / 1609.344
        if miles < 0.1 { return "here" }
        if miles < 10 { return String(format: "%.1f mi", miles) }
        return String(format: "%.0f mi", miles)
    }
}
