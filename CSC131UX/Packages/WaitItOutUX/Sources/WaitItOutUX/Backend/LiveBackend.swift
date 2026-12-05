import Foundation

/// Everything the host supplies to run the app on the team backend. Passing one to
/// `WaitItOutModel.init` makes live data the normal flow; the simulated test provider and the
/// in-app reminder previews then remain only as the explicit Demo data mode. Without one the
/// model behaves exactly as the standalone prototype.
public struct LiveBackend: Sendable {
    /// Asks the backend for departure recommendations.
    public let commuteEstimator: any CommuteEstimating
    /// Supplies the Map's driving route; `nil` keeps the schematic line.
    public let routeProvider: (any RouteProviding)?
    /// Finds places by name or address for the Map's From and To fields; `nil` leaves only
    /// the coordinate editor.
    public let placeSearch: (any PlaceSearching)?
    /// Synchronizes trips for server-side monitoring; `nil` when monitoring is not composed.
    public let tripMonitor: (any TripMonitoring)?
    /// The device's location source for the Traffic Radar; `nil` when the host has none, and
    /// the radar is then unavailable on the team backend. The position it reports places the
    /// vehicle on the route; when the trip starts at the current location, the trip's first
    /// accurate fix also pins that start (`WaitItOutModel+StartLocation`).
    public let vehicleLocator: (any VehicleLocating)?
    /// A second location source for the trip's start: read once when the Map needs where the
    /// device is, then stopped. `nil` leaves the start a saved place, as without a location
    /// source. Never the radar's own locator, whose single handler the radar owns.
    public let startLocator: (any VehicleLocating)?
    /// The device's speech output for the Traffic Radar's voice alerts; `nil` leaves the
    /// radar silent.
    public let radarSpeaker: (any RadarSpeaking)?
    /// Keeps the display awake while the Traffic Radar is open; `nil` leaves the display to
    /// the system's own timer.
    public let radarDisplayWaker: (any RadarDisplayWaking)?
    /// The server address in use, shared with the backend client.
    public let configuration: BackendConfiguration

    public init(
        commuteEstimator: any CommuteEstimating,
        routeProvider: (any RouteProviding)? = nil,
        placeSearch: (any PlaceSearching)? = nil,
        tripMonitor: (any TripMonitoring)? = nil,
        configuration: BackendConfiguration,
        vehicleLocator: (any VehicleLocating)? = nil,
        radarSpeaker: (any RadarSpeaking)? = nil,
        radarDisplayWaker: (any RadarDisplayWaking)? = nil,
        startLocator: (any VehicleLocating)? = nil
    ) {
        self.commuteEstimator = commuteEstimator
        self.routeProvider = routeProvider
        self.placeSearch = placeSearch
        self.tripMonitor = tripMonitor
        self.configuration = configuration
        self.vehicleLocator = vehicleLocator
        self.radarSpeaker = radarSpeaker
        self.radarDisplayWaker = radarDisplayWaker
        self.startLocator = startLocator
    }
}
