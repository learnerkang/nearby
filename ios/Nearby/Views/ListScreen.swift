import CoreLocation
import SwiftUI

struct ListScreen: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var settings: UserSettings
    @EnvironmentObject private var locationManager: LocationManager
    @EnvironmentObject private var filter: BrowseFilter

    @State private var now = Date.now
    @State private var query = ""

    private var origin: CLLocation? { Browse.origin(for: locationManager.currentLocation) }
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let events = store.visibleEvents(from: locationManager.currentLocation,
                                         settings: settings, now: now)
        let inRange = Browse.listings(events, when: filter.when, now: now)
        let shown = isSearching ? Browse.search(events, for: query, now: now)
                                : inRange.matching(filter.category)

        NavigationStack {
            Group {
                if !shown.isEmpty {
                    list(shown)
                } else if isSearching {
                    ContentUnavailableView.search(text: query)
                } else {
                    emptyState(hasEvents: !events.isEmpty)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                if !isSearching {
                    FilterBar(categories: inRange.categories(keeping: filter.category))
                }
            }
            .navigationTitle("Nearby")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { RadiusMenu() } }
            .searchable(text: $query, prompt: "Shows, venues, towns")
            // Declared once for the whole stack. Attaching this inside the row
            // builder would re-register it for every visible row, which SwiftUI
            // warns about and which makes the destination non-deterministic.
            .navigationDestination(for: Event.self) { EventDetailView(event: $0) }
            // Section membership is time-dependent, so re-evaluate on a timer
            // rather than letting "On now" go stale while the app sits open.
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) {
                now = $0
            }
        }
    }

    private func list(_ listings: [Listing]) -> some View {
        List {
            ForEach(Browse.sections(listings, now: now)) { section in
                Section(section.title) {
                    ForEach(section.listings) { listing in
                        NavigationLink(value: listing.event) {
                            EventRow(listing: listing, origin: origin, now: now)
                        }
                        .accessibilityIdentifier("event")
                    }
                }
            }
            freshness.listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .refreshable { await store.refresh(force: true) }
    }

    @ViewBuilder
    private var freshness: some View {
        Group {
            if store.lastError != nil {
                Text("Couldn't check for new events. Showing the last ones saved.")
            } else if let checked = store.lastChecked {
                Text("Up to date as of \(Formatters.time(checked))")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func emptyState(hasEvents: Bool) -> some View {
        if store.events.isEmpty, let error = store.lastError {
            ContentUnavailableView {
                Label("Could not load events", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") { Task { await store.refresh(force: true) } }
            }
        } else if store.events.isEmpty, store.isRefreshing || !store.hasLoaded {
            ProgressView("Loading events")
        } else if hasEvents {
            ContentUnavailableView {
                Label("Nothing on \(filter.when.phrase)", systemImage: "calendar")
            } description: {
                if let category = filter.category { Text("No \(category.label) events match.") }
            } actions: {
                Button("See everything coming up") {
                    filter.category = nil
                    filter.when = .all
                }
            }
        } else {
            ContentUnavailableView {
                Label("No events within \(Int(settings.browseRadiusMiles)) miles",
                      systemImage: "mappin.slash")
            } description: {
                Text(settings.mutedCategories.isEmpty
                     ? "Try looking further out."
                     : "You have \(settings.mutedCategories.count) categories turned off in Settings.")
            } actions: {
                Button("Show everything") {
                    settings.browseRadiusMiles = 100
                    settings.mutedCategories = []
                }
            }
        }
    }
}
