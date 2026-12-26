import CoreLocation
import SwiftUI

struct EventRow: View {
    let listing: Listing
    let origin: CLLocation?
    var now: Date = .now
    /// Off under a day heading, where the day would only repeat it.
    var showsDay = false

    /// Large text needs the room more than it needs tidy one-line rows.
    @Environment(\.dynamicTypeSize) private var typeSize

    private var event: Event { listing.event }
    private var isNow: Bool { event.isHappeningNow(asOf: now) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterImage(event: event, maxPixels: 240)
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if isNow { NowBadge() }
                    Text(Formatters.when(event, now: now, showsDay: showsDay))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                }
                Text(event.title)
                    .font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(event.venue.name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                if !details.isEmpty {
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts: [String] = []
        if let city = event.venue.city { parts.append(city) }
        if let origin { parts.append(Formatters.distance(event.distance(from: origin))) }
        if let price = event.priceLabel { parts.append(price) }
        if listing.laterDates > 0 {
            parts.append("+\(listing.laterDates) more date\(listing.laterDates == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }
}

struct NowBadge: View {
    var body: some View {
        Text("NOW")
            .font(.caption2.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.red, in: Capsule())
    }
}
