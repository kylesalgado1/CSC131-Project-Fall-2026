import Foundation

/// Where the trip's start stands when it follows the device's current location.
public enum StartLocationStatus: Equatable, Sendable {
    /// The start is a saved place: the user picked one, the Demo data mode is in use, or the
    /// host has no location source for the start.
    case savedPlace
    /// The start follows the device, and its position has not been read yet.
    case locating
    /// The start is the device's position as last read ("Current Location").
    case located
    /// The start follows the device, but location access is off for this app.
    case denied
    /// The start follows the device, but Precise Location is off for this app, so no position
    /// is read.
    case approximate
}

/// Bookkeeping for reading the start's position. Not observed and never stored.
struct StartLocating {
    /// Unique per read, so a report from an earlier read is dropped.
    var token: UInt64 = 0
    /// True while the start's location source is running.
    var isRunning = false
}

/// The trip's start at the device's current location (team backend only). While
/// `UserPreferences.startsAtCurrentLocation` is on, the start (`places.home`) is the device's
/// position, stored as a place named "Current Location", so the route, the leave-home times
/// and the pins all go from where the device is to the destination.
///
/// The position is read at a few moments only, never continuously, so a moving device does not
/// ask for a new route on every fix:
/// - through the host's start locator (`refreshStartLocation()`), which is stopped again after
///   the first accurate fix: once stored preferences have loaded, when the Map is shown, when
///   the app returns to the foreground with the Map on screen, when a trip ends, and when the
///   data mode or server address changes back to the team backend;
/// - when "Current Location" is chosen for the start (`useCurrentLocationAsStart()`);
/// - when a trip starts: the first accurate fix of the radar's live session pins the start for
///   that trip (`pinTripStartIfNeeded(with:)`), as the team's React Native app does. It is not
///   updated again while the trip runs, and there is no automatic re-routing.
///
/// A new position replaces the start only when it is at least `startMoveThresholdMeters` from
/// the stored one, or when no position was stored yet. The start's coordinate is sent to the
/// team backend as the route's and the leave-home requests' origin, like any other start; the
/// moving position during a trip never is.
extension WaitItOutModel {
    /// The start's name while it is the device's position.
    public nonisolated static let currentLocationName = "Current Location"
    /// A fix less accurate than this is not used for the start (the tracker's own limit).
    static let startAccuracyLimitMeters: Double = 100
    /// How far the device must be from the stored start before the start moves with it.
    static let startMoveThresholdMeters: Double = 100

    /// True when the start can follow the device: the team backend is in use and the host
    /// composed a start locator.
    public var canLocateStart: Bool {
        usesLiveBackend && liveBackend?.startLocator != nil
    }

    /// True when the app may read the device's position at all: for the start or for the
    /// Traffic Radar. The data and permission wording uses it, so nothing says "no location
    /// permission is used" while either one can ask.
    public var usesDeviceLocation: Bool {
        radarLocatesVehicle || canLocateStart
    }

    /// True when the start follows the device's current location.
    public var usesCurrentLocationStart: Bool {
        canLocateStart && preferences.startsAtCurrentLocation
    }

    /// True when the stored start is a position read from the device.
    public var startIsCurrentLocation: Bool {
        places.home.name == Self.currentLocationName
    }

    /// True while the start follows the device but has no usable position: none was stored
    /// yet, or location access is now off or approximate, so a stored one cannot be kept
    /// current. Nothing is drawn, routed, planned or monitored from the old start meanwhile.
    public var isStartPending: Bool {
        usesCurrentLocationStart
            && (!startIsCurrentLocation || startLocationAccess.isRefused || startLocationAccess.isApproximate)
    }

    /// Where the start stands, for the Map's From row and the place search.
    public var startLocationStatus: StartLocationStatus {
        guard usesCurrentLocationStart else { return .savedPlace }
        // A stored position is not "Current Location" once access to the location is off.
        if startLocationAccess.isRefused {
            return .denied
        }
        if startLocationAccess.isApproximate {
            return .approximate
        }
        return startIsCurrentLocation ? .located : .locating
    }

    /// "Current Location" in the place search: the start follows the device again, and its
    /// position is read now.
    public func useCurrentLocationAsStart() {
        if !preferences.startsAtCurrentLocation {
            preferences.startsAtCurrentLocation = true
            persistPreferences()
            // The saved place is no longer the start: until the position is read nothing is
            // drawn, routed or planned from it.
            placesDidChange()
        }
        refreshStartLocation()
    }

    /// Makes `place` the start, picked from the search or typed in the editor: the start stops
    /// following the device. Everything is asked again even when the place equals the stored
    /// one, since the start was pending until now.
    func setSavedStart(_ place: CommutePlace) {
        let wasFollowing = startBecameSavedPlace()
        if places.home != place {
            setPlace(place, for: .home)
        } else if wasFollowing {
            placesDidChange()
        }
    }

    /// Reads the device's position once for the start, when the start follows the device and
    /// no trip is under way. The Map calls it when it is shown and when the app returns to the
    /// foreground. Does nothing while a read is running.
    public func refreshStartLocation() {
        // Not before stored preferences load: they decide the data mode and whether the start
        // follows the device at all. The load calls this again once it is done.
        guard preferencesStatus != .notLoaded, usesCurrentLocationStart, radarTracking.session == nil,
              let locator = liveBackend?.startLocator else {
            stopLocatingStart()
            return
        }
        guard !startLocating.isRunning else { return }
        startLocating.token &+= 1
        let token = startLocating.token
        startLocating.isRunning = true
        locator.start { [weak self] event in
            self?.startLocatorDidReport(event, token: token)
        }
    }

    /// Stops a running read, for example when the Map is no longer shown.
    public func stopLocatingStart() {
        guard startLocating.isRunning else { return }
        startLocating.isRunning = false
        startLocating.token &+= 1
        liveBackend?.startLocator?.stop()
    }

    /// A saved place became the start: the start no longer follows the device. Returns true
    /// when it did until now.
    @discardableResult
    func startBecameSavedPlace() -> Bool {
        stopLocatingStart()
        guard preferences.startsAtCurrentLocation else { return false }
        preferences.startsAtCurrentLocation = false
        persistPreferences()
        return true
    }

    /// The Demo data mode never shows the device's position: a stored "Current Location"
    /// start goes back to the labeled sample home there. The flag stays, so returning to the
    /// team backend reads the position again.
    func startLeftLiveMode() {
        stopLocatingStart()
        guard !usesLiveBackend, startIsCurrentLocation else { return }
        preferences.places.home = samplePlaces.home
        persistPreferences()
    }

    /// Why a trip has no leave-home time while the start is pending, or `nil` when it is not.
    var pendingStartMessage: String? {
        guard isStartPending else { return nil }
        switch startLocationStatus {
        case .denied:
            return "Location access is off, so this trip has no start. Turn it on in Settings, or choose a start on the Map."
        case .approximate:
            return "Precise Location is off, so this trip has no start. Turn it on in Settings, or choose a start on the Map."
        case .locating, .located, .savedPlace:
            return "Waiting for your current location, the trip's start. Open the Map to find it."
        }
    }

    /// The trip's first accurate fix pins its start, once per live radar session. Returns true
    /// when the start moved, which asks for the route from the new start.
    func pinTripStartIfNeeded(with fix: VehicleFix) -> Bool {
        guard !radarTracking.hasPinnedStart, usesCurrentLocationStart,
              fix.isValid, fix.horizontalAccuracyMeters <= Self.startAccuracyLimitMeters else {
            return false
        }
        radarTracking.hasPinnedStart = true
        return adoptStart(at: fix.coordinate)
    }

    private func startLocatorDidReport(_ event: VehicleLocationEvent, token: UInt64) {
        guard token == startLocating.token, startLocating.isRunning else { return }
        switch event {
        case .authorization(let authorization):
            let wasPending = isStartPending
            if startLocationAccess != authorization {
                startLocationAccess = authorization
            }
            if authorization.isRefused || authorization.isApproximate {
                stopLocatingStart()
            }
            // Access turned off (or back on) for a stored position: the route, leave-home
            // times and monitoring follow whether the start can be used.
            if isStartPending != wasPending {
                placesDidChange()
            }
        case .fix(let fix):
            guard usesCurrentLocationStart, radarTracking.session == nil else {
                stopLocatingStart()
                return
            }
            guard fix.isValid, fix.horizontalAccuracyMeters <= Self.startAccuracyLimitMeters else { return }
            stopLocatingStart()
            adoptStart(at: fix.coordinate)
        }
    }

    /// Stores `coordinate` as the start when there is no current-location start yet or the
    /// device has moved far enough from it. Returns true when the start changed.
    @discardableResult
    private func adoptStart(at coordinate: GeoCoordinate) -> Bool {
        if startIsCurrentLocation, places.home.coordinate.distance(to: coordinate) < Self.startMoveThresholdMeters {
            return false
        }
        guard let place = try? CommutePlace(name: Self.currentLocationName, coordinate: coordinate) else { return false }
        setPlace(place, for: .home)
        return true
    }
}
