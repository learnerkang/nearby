import SwiftUI

/// When and what, pinned above both the list and the map.
struct FilterBar: View {
    @EnvironmentObject private var filter: BrowseFilter

    /// Only categories with something on, so no chip leads to an empty screen.
    let categories: [EventCategory]

    var body: some View {
        VStack(spacing: 10) {
            Picker("When", selection: $filter.when) {
                ForEach(BrowseWhen.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("All", symbol: nil, isOn: filter.category == nil) { filter.category = nil }
                    ForEach(categories) { category in
                        chip(category.label, symbol: category.symbolName,
                             isOn: filter.category == category) {
                            filter.category = filter.category == category ? nil : category
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func chip(_ title: String, symbol: String?, isOn: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.caption) }
                Text(title).font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// How far out to look. Also in Settings, but this is where it is needed.
struct RadiusMenu: View {
    @EnvironmentObject private var settings: UserSettings

    var body: some View {
        Menu {
            Picker("Show events within", selection: $settings.browseRadiusMiles) {
                ForEach([10.0, 25, 50, 100], id: \.self) { Text("Within \(Int($0)) miles").tag($0) }
            }
        } label: {
            Text("\(Int(settings.browseRadiusMiles)) mi")
        }
        .accessibilityLabel("Showing events within \(Int(settings.browseRadiusMiles)) miles")
    }
}

extension Array where Element == Listing {
    /// Categories present, in their usual order, keeping the chosen one visible.
    func categories(keeping chosen: EventCategory?) -> [EventCategory] {
        let present = Set(map(\.event.category))
        return EventCategory.allCases.filter { present.contains($0) || $0 == chosen }
    }

    func matching(_ category: EventCategory?) -> [Listing] {
        guard let category else { return self }
        return filter { $0.event.category == category }
    }
}
