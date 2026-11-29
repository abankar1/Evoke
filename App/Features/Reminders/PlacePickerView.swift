import CoreLocation
import MapKit
import EvokeCore
import SwiftUI

/// Search for a place, then say how close counts and whether it's arriving or leaving.
struct PlacePickerView: View {
    private enum Direction: String, CaseIterable, Identifiable {
        case arriving = "Arriving"
        case leaving = "Leaving"
        case both = "Both"

        var id: String { rawValue }
    }

    private static let radii: ClosedRange<Double> = 100...2_000

    @Binding var place: LocationTrigger?

    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var isSearching = false
    @State private var searchFailed = false

    var body: some View {
        Form {
            Section {
                TextField("Search for a place or address", text: $query)
                    .submitLabel(.search)
                    .onSubmit(search)
                if isSearching {
                    ProgressView()
                }
                if searchFailed {
                    Text("Nothing found. Check the spelling or your connection.")
                        .foregroundStyle(.secondary)
                }
                ForEach(results, id: \.self) { item in
                    Button {
                        choose(item)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.name ?? "Place")
                                .foregroundStyle(.primary)
                            if let address = Self.shortAddress(of: item) {
                                Text(address)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let place {
                details(place)
            }
        }
        .navigationTitle("Place")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func details(_ place: LocationTrigger) -> some View {
        let center = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        return Group {
            Section(place.placeName) {
                Map(position: .constant(.region(region(center: center, radius: place.radius)))) {
                    Marker(place.placeName, coordinate: center)
                    MapCircle(center: center, radius: place.radius)
                        .foregroundStyle(Theme.Fill.accentWash)
                        .stroke(Theme.Palette.accent, lineWidth: 1)
                }
                .frame(height: 200)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text("Within \(Measurement(value: place.radius, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)))")
                    Slider(
                        value: Binding { place.radius } set: { self.place?.radius = $0 },
                        in: Self.radii, step: 50)
                    .accessibilityLabel("Distance")
                }
            }
            Section("Remind Me When") {
                Picker("Direction", selection: direction) {
                    ForEach(Direction.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle("Every Time", isOn: Binding { place.repeats } set: { self.place?.repeats = $0 })
            }
        }
    }

    private var direction: Binding<Direction> {
        Binding {
            guard let place else { return .arriving }
            if place.onArrive && place.onLeave { return .both }
            return place.onLeave ? .leaving : .arriving
        } set: { choice in
            self.place?.onArrive = choice != .leaving
            self.place?.onLeave = choice != .arriving
        }
    }

    private func region(center: CLLocationCoordinate2D, radius: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(center: center, latitudinalMeters: radius * 3, longitudinalMeters: radius * 3)
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSearching = true
        searchFailed = false
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        Task {
            let items = (try? await MKLocalSearch(request: request).start())?.mapItems ?? []
            results = Array(items.prefix(8))
            searchFailed = items.isEmpty
            isSearching = false
        }
    }

    /// The street and town. iOS 26 gives them directly; before that they're put together from the placemark.
    private static func shortAddress(of item: MKMapItem) -> String? {
        if #available(iOS 26.0, *) { return item.address?.shortAddress }
        let placemark = item.placemark
        let street = [placemark.subThoroughfare, placemark.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let parts = [street.isEmpty ? nil : street, placemark.locality].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func choose(_ item: MKMapItem) {
        let coordinate: CLLocationCoordinate2D
        if #available(iOS 26.0, *) {
            coordinate = item.location.coordinate
        } else {
            coordinate = item.placemark.coordinate
        }
        place = LocationTrigger(
            latitude: coordinate.latitude, longitude: coordinate.longitude, radius: place?.radius ?? 200,
            placeName: item.name ?? "Place", onArrive: place?.onArrive ?? true, onLeave: place?.onLeave ?? false,
            repeats: place?.repeats ?? false)
        results = []
        query = ""
    }
}
