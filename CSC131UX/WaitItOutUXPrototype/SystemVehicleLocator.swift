import CoreLocation
import WaitItOutUX

/// The host's `VehicleLocating` adapter: the device's position, read from the system's location
/// service, which the package never names. This is the only file in the app that may name the
/// location manager (`scripts/check_project_structure.py`). The host makes two instances
/// (`AppDependencies`): the Traffic Radar's (`LiveBackend.vehicleLocator`) and the trip's
/// start's (`LiveBackend.startLocator`), which the model runs only to read the current-location
/// start once and then stops (`WaitItOutModel+StartLocation`).
///
/// What it does, and nothing more:
/// - Access is requested for use while the app is open only, and only during a running
///   session (an open radar, or a read of the start): when the session starts and the driver
///   has not been asked, and again when the session's access falls back to "not asked", which
///   is what an access given once ("Allow Once") does after the app was out of use. Nothing
///   asks while no session runs. There is no request for access at all times, no background
///   update, and no background mode.
/// - Access to an approximate location only (Precise Location switched off) is reported as
///   such and no position is read meanwhile: an area kilometres wide cannot place a vehicle
///   on a road. The location manager is kept, so switching Precise Location on is heard.
/// - A location manager is kept only between `start` and `stop`, so no position is read while
///   no session runs. Reading the authorization while stopped looks at a manager that is
///   let go at once: it reads no position and shows no prompt.
/// - Every fix is handed to the model as it was measured. The radar's fixes are used only on
///   this device, to place the vehicle on the route it already has; no request to the backend
///   carries them. The one exception is the trip's start when it follows the device: one fix
///   becomes the start, which is sent as the route's origin like any start.
///
/// The radar is an awareness aid for road congestion that a traffic service reported. The
/// position only says where on the planned route the vehicle is.
@MainActor
final class SystemVehicleLocator: NSObject, VehicleLocating {
    /// The running location manager, or `nil` while stopped.
    private var manager: CLLocationManager?
    /// Where the events of the running session go.
    private var onEvent: (@MainActor (VehicleLocationEvent) -> Void)?
    /// The authorization last reported in this session, so that only a change is reported again.
    private var reported: VehicleLocationAuthorization?
    /// True while position updates are switched on.
    private var isUpdating = false

    /// The authorization as it stands. Reading it shows no prompt.
    var authorization: VehicleLocationAuthorization {
        let manager = manager ?? CLLocationManager()
        return Self.authorization(for: manager.authorizationStatus, accuracy: manager.accuracyAuthorization)
    }

    /// Starts a session: reports the authorization at once, asks for access while the app is
    /// in use when the driver has not been asked yet, and switches the updates on as soon as
    /// access to a precise location is allowed.
    func start(onEvent: @escaping @MainActor (VehicleLocationEvent) -> Void) {
        stop()
        let manager = CLLocationManager()
        manager.delegate = self
        // A vehicle following a road. Fixes keep coming while it stands still, because the
        // radar reads 20 seconds without one as "Waiting for your position".
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        self.manager = manager
        self.onEvent = onEvent
        // Reports the authorization, and asks when the driver has not been asked.
        authorizationDidChange(to: manager.authorizationStatus, accuracy: manager.accuracyAuthorization, from: ObjectIdentifier(manager))
    }

    /// Ends the session: the updates stop, the location manager is let go, and nothing more
    /// is reported.
    func stop() {
        manager?.stopUpdatingLocation()
        manager?.delegate = nil
        manager = nil
        onEvent = nil
        reported = nil
        isUpdating = false
    }

    /// True when `source` is the running session's location manager. A report from an earlier
    /// session is dropped.
    private func isCurrent(_ source: ObjectIdentifier) -> Bool {
        manager.map(ObjectIdentifier.init) == source
    }

    /// The session's authorization as the system gives it now: at the start, and whenever the
    /// driver changes the access or the Precise Location switch. Updates run only while access
    /// to a precise location is allowed. Only a change is reported.
    ///
    /// A change to "not asked" asks again, once per change. A session starts that way when
    /// the driver was never asked, and comes back to it when an access given once ("Allow
    /// Once") has run out; without asking again the radar would wait for a position for the
    /// rest of the drive. Should the system drop that request because the app is not active
    /// at that moment, the model starts the session again when the app is active
    /// (`WaitItOutModel.radarAppActivityDidChange`), which comes through here once more.
    private func authorizationDidChange(to status: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization, from source: ObjectIdentifier) {
        guard isCurrent(source), let manager else { return }
        let authorization = Self.authorization(for: status, accuracy: accuracy)
        if authorization == .authorized, !isUpdating {
            isUpdating = true
            manager.startUpdatingLocation()
        } else if authorization != .authorized, isUpdating {
            isUpdating = false
            manager.stopUpdatingLocation()
        }
        guard reported != authorization else { return }
        reported = authorization
        onEvent?(.authorization(authorization))
        // The handler may have ended the session; then nobody is asked.
        if authorization == .notDetermined, isCurrent(source) {
            manager.requestWhenInUseAuthorization()
        }
    }

    private func deliver(_ fixes: [VehicleFix], from source: ObjectIdentifier) {
        for fix in fixes {
            // Checked for every fix: the handler may have stopped the session meanwhile.
            guard isCurrent(source), let onEvent else { return }
            onEvent(.fix(fix))
        }
    }

    /// Runs `body` on the main actor: at once when already on the main thread, which is where
    /// the location manager reports because it was made there, so the order of the reports
    /// is kept; otherwise after a hop.
    nonisolated private func onMain(_ body: @escaping @MainActor @Sendable (SystemVehicleLocator) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { body(self) }
        } else {
            Task { @MainActor in body(self) }
        }
    }

    /// Access while the app is in use is all this app asks for. Access at all times, which
    /// only the driver could grant in the system's settings, allows the same reading and
    /// nothing more here. Allowed access counts as precise only when the system says the
    /// accuracy is full; the package's rule (`reported(isPrecise:)`) turns anything less into
    /// `.approximate`.
    nonisolated static func authorization(for status: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization) -> VehicleLocationAuthorization {
        let access: VehicleLocationAuthorization
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            access = .authorized
        case .denied:
            access = .denied
        case .restricted:
            access = .restricted
        case .notDetermined:
            access = .notDetermined
        @unknown default:
            access = .notDetermined
        }
        return access.reported(isPrecise: accuracy == .fullAccuracy)
    }

    /// One measured position as the package's plain value, or `nil` when the location service
    /// marked it invalid. The rule itself is the package's (`VehicleFix.measured`), where it
    /// is tested.
    nonisolated static func fix(from location: CLLocation) -> VehicleFix? {
        VehicleFix.measured(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            horizontalAccuracyMeters: location.horizontalAccuracy,
            speedMetersPerSecond: location.speed,
            timestamp: location.timestamp
        )
    }
}

extension SystemVehicleLocator: CLLocationManagerDelegate {
    /// Called once when the session's location manager is made and again whenever the driver
    /// changes the access or the Precise Location switch, in the prompt or in the system's
    /// settings, and when an access given once runs out.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let source = ObjectIdentifier(manager)
        let status = manager.authorizationStatus
        let accuracy = manager.accuracyAuthorization
        onMain { $0.authorizationDidChange(to: status, accuracy: accuracy, from: source) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let source = ObjectIdentifier(manager)
        let fixes = locations.compactMap(Self.fix(from:))
        guard !fixes.isEmpty else { return }
        onMain { $0.deliver(fixes, from: source) }
    }

    /// A failed reading is not reported: a refusal arrives as an authorization change, and
    /// any other silence shows in the radar as "Waiting for your position" by itself.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
