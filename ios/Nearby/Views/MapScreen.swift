import CoreLocation
import MapKit
import SwiftUI

struct MapScreen: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var settings: UserSettings
    @EnvironmentObject private var locationManager: LocationManager
    @EnvironmentObject private var filter: BrowseFilter

    @State private var camera: MapCameraPosition = .automatic
    /// North-south extent of the visible map, which sets how much to cluster.
    @State private var visibleMetres: CLLocationDistance = 100_000
    @State private var selected: VenueGroup?
    @State private var now = Date.now

    var body: some View {
        let events = store.visibleEvents(from: locationManager.currentLocation,
                                         settings: settings, now: now)
        let inRange = Browse.listings(events, when: filter.when, now: now)
        let venues = Browse.venues(inRange.matching(filter.category))

        NavigationStack {
            Map(position: $camera) {
                UserAnnotation()
                // A pin needs about a fourteenth of the screen to be tappable.
                ForEach(Browse.clusters(venues, within: visibleMetres / 14)) { cluster in
                    Annotation(cluster.venues.count == 1 ? cluster.venues[0].name : "",
                               coordinate: cluster.coordinate) {
                        pin(for: cluster)
                    }
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                visibleMetres = context.region.span.latitudeDelta * 111_000
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                FilterBar(categories: inRange.categories(keeping: filter.category))
            }
            .navigationTitle("Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { RadiusMenu() } }
            .sheet(item: $selected) { venue in
                VenueSheet(venue: venue, now: now)
                    .presentationDetents([.medium, .large])
            }
            .onAppear { frame(venues.map(\.coordinate)) }
            // The pins just changed; show where they are now.
            .onChange(of: venues.map(\.id)) { _, _ in
                withAnimation { frame(venues.map(\.coordinate)) }
            }
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) {
                now = $0
            }
            .overlay(alignment: .bottom) {
                if venues.isEmpty && store.hasLoaded {
                    Text("Nothing on \(filter.when.phrase) within \(Int(settings.browseRadiusMiles)) miles")
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 24)
                }
            }
        }
    }

    /// One event shows what it is; several show how many. A red ring means
    /// something there is on right now.
    private func pin(for cluster: VenueCluster) -> some View {
        let listings = cluster.listings
        let isNow = listings.contains { $0.event.isHappeningNow(asOf: now) }
        return Button { open(cluster) } label: {
            Group {
                if listings.count == 1 {
                    Image(systemName: listings[0].event.category.symbolName)
                        .font(.system(size: 14, weight: .bold))
                } else {
                    Text("\(listings.count)").font(.system(size: 15, weight: .bold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 36, height: 36)
            .background(listings.count == 1 ? AnyShapeStyle(listings[0].event.category.tint)
                                            : AnyShapeStyle(.tint), in: Circle())
            .overlay(Circle().strokeBorder(isNow ? .red : .white, lineWidth: isNow ? 3 : 2))
            .shadow(radius: 2, y: 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pin")
        .accessibilityLabel(listings.count == 1
            ? "\(listings[0].event.title) at \(cluster.venues[0].name)"
            : "\(listings.count) events" + (cluster.venues.count == 1 ? " at \(cluster.venues[0].name)" : ""))
    }

    private func open(_ cluster: VenueCluster) {
        guard cluster.venues.count > 1 else {
            selected = cluster.venues[0]
            return
        }
        withAnimation { frame(cluster.venues.map(\.coordinate), includingUser: false) }
    }

    /// Fit the pins, and the user when they are in the area. Falls back to the
    /// region the snapshot covers, never a default on the wrong continent.
    private func frame(_ pins: [CLLocationCoordinate2D], includingUser: Bool = true) {
        var points = pins
        if includingUser, let origin = Browse.origin(for: locationManager.currentLocation) {
            points.append(origin.coordinate)
        }
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        guard let south = lats.min(), let north = lats.max(),
              let west = lons.min(), let east = lons.max() else {
            camera = .region(MKCoordinateRegion(center: AppConfig.fallbackCenter,
                                                latitudinalMeters: 30_000,
                                                longitudinalMeters: 30_000))
            return
        }
        camera = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (south + north) / 2,
                                           longitude: (west + east) / 2),
            // Room around the edge, and never closer than a city block or so.
            span: MKCoordinateSpan(latitudeDelta: max((north - south) * 1.4, 0.004),
                                   longitudeDelta: max((east - west) * 1.4, 0.004))
        ))
    }
}

/// What is on at one spot. A single event opens straight to its details.
struct VenueSheet: View {
    let venue: VenueGroup
    let now: Date

    @EnvironmentObject private var locationManager: LocationManager

    var body: some View {
        NavigationStack {
            Group {
                if venue.listings.count == 1 {
                    EventDetailView(event: venue.listings[0].event, posterHeight: 120)
                } else {
                    List(venue.listings) { listing in
                        NavigationLink(value: listing.event) {
                            EventRow(listing: listing,
                                     origin: Browse.origin(for: locationManager.currentLocation),
                                     now: now, showsDay: true)
                        }
                    }
                    .listStyle(.plain)
                    .navigationTitle(venue.name)
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
            .navigationDestination(for: Event.self) { EventDetailView(event: $0) }
        }
    }
}
