import MapKit
import SwiftUI
import TomTomKit
import WaitItOutCore

/// Home, the destination, and TomTom's route between them when there is one.
struct TripMap: View {
    let home: Place
    let destination: Place
    let path: [GeoCoordinate]
    @Binding var position: MapCameraPosition
    var interactive = true

    /// The route as identified content, so MapKit adds, replaces, or removes the line when an
    /// estimate arrives after the map is on screen.
    private struct RouteLine: Identifiable {
        let id: String
        let coordinates: [CLLocationCoordinate2D]
    }

    private var routeLines: [RouteLine] {
        guard path.count > 1, let first = path.first, let last = path.last else { return [] }
        let id = "\(path.count)-\(first.latitude),\(first.longitude)-\(last.latitude),\(last.longitude)"
        return [RouteLine(id: id, coordinates: path.map(\.location))]
    }

    var body: some View {
        Map(position: $position, interactionModes: interactive ? .all : []) {
            ForEach(routeLines) { line in
                MapPolyline(coordinates: line.coordinates)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: line.coordinates)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            Marker("Home", systemImage: "house.fill", coordinate: home.coordinate.location)
                .tint(.teal)
            Marker(destination.name, systemImage: "building.columns.fill", coordinate: destination.coordinate.location)
                .tint(.indigo)
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
        }
        // MapKit on iOS 27 does not draw a polyline added to a map already on screen, so a new
        // route rebuilds the map. The camera position lives outside, so the view does not jump.
        .id(routeLines.first?.id ?? "no-route")
    }

    /// The smallest box holding every point, enlarged by `padding` and never under 0.02 degrees.
    static func region(fitting points: [GeoCoordinate], padding: Double = 1.5) -> MKCoordinateRegion {
        let latitudes = points.map(\.latitude)
        let longitudes = points.map(\.longitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(), let minLon = longitudes.min(), let maxLon = longitudes.max() else {
            return MKCoordinateRegion(center: Place.sampleCampus.coordinate.location, span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1))
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: min(170, max((maxLat - minLat) * padding, 0.02)), longitudeDelta: min(350, max((maxLon - minLon) * padding, 0.02)))
        return MKCoordinateRegion(center: center, span: span)
    }
}

/// A small, still map of the route for the details sheet.
struct RoutePreviewMap: View {
    let home: Place
    let destination: Place
    let path: [GeoCoordinate]
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        TripMap(home: home, destination: destination, path: path, position: $position, interactive: false)
            .onAppear {
                position = .region(TripMap.region(fitting: [home.coordinate, destination.coordinate] + path, padding: 2.1))
            }
            .accessibilityLabel("Map of the TomTom route between \(home.name) and \(destination.name)")
    }
}

/// What the app says about turn-by-turn navigation.
enum NavigationAvailability {
    static let explanation = "The route and travel time come from TomTom and are shown here. TomTom does not document a way for another app to open its navigation app with a destination, so there is no Open in TomTom button; use this route and the leave time instead."
}

extension GeoCoordinate {
    var location: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
