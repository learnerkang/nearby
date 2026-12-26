import CoreLocation
import MapKit
import SwiftUI

struct EventDetailView: View {
    let event: Event
    /// Smaller in the map's half-height sheet, so the title and time still show.
    var posterHeight: CGFloat = 230

    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var locationManager: LocationManager
    @Environment(\.openURL) private var openURL
    @State private var showsAllDates = false

    private static let datesShownFirst = 4

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if event.imageURL != nil {
                    PosterImage(event: event, maxPixels: 1200, symbolSize: 44)
                        .frame(height: posterHeight)
                }
                VStack(alignment: .leading, spacing: 20) {
                    header
                    facts
                    if let description = event.description, !description.isEmpty {
                        block("About") { Text(description).foregroundStyle(.secondary) }
                    }
                    if !lineup.isEmpty {
                        block("Line-up") {
                            Text(lineup.joined(separator: ", ")).foregroundStyle(.secondary)
                        }
                    }
                    moreDates
                    Text("Listed by \(event.sourceLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
            }
            .padding(.top, event.imageURL == nil ? 16 : 0)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = event.url {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url, subject: Text(event.title), message: Text(shareText))
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label(event.category.label, systemImage: event.category.symbolName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(event.category.tint)
                if event.isHappeningNow() { NowBadge() }
            }
            Text(event.title).font(.title2.bold())
        }
    }

    // MARK: When, where, how much

    private var facts: some View {
        VStack(alignment: .leading, spacing: 14) {
            if event.isRun {
                // The listing gives only opening and closing dates.
                fact("calendar", Formatters.when(event), "Check the event page for show times")
            } else {
                fact("calendar", Formatters.fullDate(event.start),
                     Formatters.hours(event)
                        // Be honest about precision rather than inventing a time.
                        + (event.startIsEstimated ? " (approximate)" : ""))
            }
            fact("mappin.and.ellipse", event.venue.name, whereDetail)
            if let price = event.priceLabel { fact("ticket", price, nil) }
        }
    }

    private var whereDetail: String? {
        var parts = [event.venue.shortAddress].filter { !$0.isEmpty }
        if let origin = Browse.origin(for: locationManager.currentLocation) {
            parts.append(Formatters.distance(event.distance(from: origin)))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Extra

    /// A line-up that only repeats the title is not worth a heading.
    private var lineup: [String] {
        event.performers.count == 1 && event.title.localizedCaseInsensitiveContains(event.performers[0])
            ? [] : event.performers
    }

    @ViewBuilder
    private var moreDates: some View {
        let dates = Browse.otherDates(of: event, in: store.events)
        if !dates.isEmpty {
            block("Other dates") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(showsAllDates ? dates : Array(dates.prefix(Self.datesShownFirst))) { date in
                        NavigationLink(value: date) {
                            HStack {
                                Text(date.isRun ? Formatters.when(date) : Formatters.fullDate(date.start))
                                Spacer()
                                if !date.isRun {
                                    Text(Formatters.time(date.start, estimated: date.startIsEstimated))
                                        .foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                    if !showsAllDates && dates.count > Self.datesShownFirst {
                        Button("Show all \(dates.count) dates") { showsAllDates = true }
                            .padding(.vertical, 11)
                    }
                }
            }
        }
    }

    private func block(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
        }
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 10) {
            if let url = event.url {
                Button { openURL(url) } label: {
                    Label(event.sellsTickets ? "Get tickets" : "Event page",
                          systemImage: event.sellsTickets ? "ticket" : "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            Button(action: openInMaps) {
                Label("Directions", systemImage: "arrow.triangle.turn.up.right.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var shareText: String {
        let when = event.isRun ? Formatters.when(event)
                               : "\(Formatters.fullDate(event.start)), \(Formatters.hours(event))"
        return "\(event.title)\n\(when)\n\(event.venue.name)"
    }

    private func openInMaps() {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: event.coordinate))
        item.name = event.venue.name
        item.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
        ])
    }
}
