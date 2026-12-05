import Foundation

/// Whether the app may read the vehicle's position, as the device's location source reports
/// it. The Traffic Radar asks for access only while the app is in use, never in the background.
public enum VehicleLocationAuthorization: Equatable, Hashable, Sendable, CaseIterable {
    /// The driver has not been asked yet, or an access they gave for one use has run out,
    /// which a device reports the same way. Starting the locator is what asks.
    case notDetermined
    /// Access is allowed while the app is in use.
    case authorized
    /// Access is allowed while the app is in use, but only to an approximate location: the
    /// driver switched Precise Location off for this app. Such a position is a wide area, not
    /// a point, and cannot place the vehicle on a road. A location source reports this
    /// instead of `authorized` wherever the platform can tell the two apart.
    case approximate
    /// The driver refused access for this app.
    case denied
    /// Access is switched off by a restriction the driver cannot lift here.
    case restricted

    /// True for `denied` and `restricted`: the radar then reads "Location access is off for
    /// this app" (`RadarUnknownReason.locationDenied`).
    public var isRefused: Bool {
        switch self {
        case .denied, .restricted: return true
        case .notDetermined, .authorized, .approximate: return false
        }
    }

    /// True for `approximate`: the radar then reads "Precise Location is off for this app"
    /// (`RadarUnknownReason.approximateLocation`).
    public var isApproximate: Bool {
        self == .approximate
    }

    /// This access as a location source reports it once it knows whether the location it
    /// would be given is precise. Allowed access to an approximate location only is
    /// `approximate`, never `authorized`. Every other access is reported as it is, because
    /// precision says nothing while access is not allowed. The host's adapter maps the
    /// system's answer through here, so the rule is tested in the package and the adapter
    /// decides nothing.
    public func reported(isPrecise: Bool) -> VehicleLocationAuthorization {
        self == .authorized && !isPrecise ? .approximate : self
    }
}

/// One thing a running locator reports: the authorization as it stands or changed, or a new
/// position fix.
public enum VehicleLocationEvent: Equatable, Sendable {
    /// The authorization, reported once after `start` and again whenever it changes.
    case authorization(VehicleLocationAuthorization)
    /// A position fix, in the order the source measured them.
    case fix(VehicleFix)
}

/// The device's location source, as far as the Traffic Radar needs it. Implemented by the
/// host over the system's location service; the package never names that service.
///
/// Rules for an implementation:
/// - Access is requested for use while the app is open only, and only during a running
///   session (the radar's, or the start's one-shot read): by `start` when the driver has not been asked yet, and again when the access of
///   a running session falls back to `notDetermined`, which is what an access given for one
///   use does once the app has been out of use. Nothing asks while the radar is closed. No
///   background updates.
/// - `start` reports the authorization and then every fix through `onEvent`, on the main
///   actor, until `stop`. A second `start` replaces the first handler.
/// - Access to an approximate location only is reported as `.approximate`, never as
///   `.authorized`, and reported again when the driver switches Precise Location on or off.
/// - `stop` ends the updates. Nothing is reported after it.
///
/// The moving position stays on the device: the model uses it to place the vehicle on the route
/// it already has, and never sends it. The one exception is the trip's start when it follows
/// the device (`WaitItOutModel+StartLocation`): one fix, read once, becomes the start, which is
/// sent as the route's origin like any start. The host composes a second instance for that
/// read (`LiveBackend.startLocator`), so the radar's own handler is never replaced.
@MainActor
public protocol VehicleLocating: AnyObject, Sendable {
    /// The authorization as it stands, read without asking the driver anything.
    var authorization: VehicleLocationAuthorization { get }

    /// Starts position updates, asking the driver for access first when they have not been
    /// asked yet. Starting a running locator again starts a new session, which asks in the
    /// same way. Events arrive on the main actor.
    func start(onEvent: @escaping @MainActor (VehicleLocationEvent) -> Void)

    /// Stops position updates.
    func stop()
}

extension VehicleFix {
    /// A fix from the plain numbers a location source measured, or `nil` when the source
    /// marked the position itself as invalid. The host's adapter builds every fix through
    /// here, so the rule is tested in the package and the adapter decides nothing.
    ///
    /// - The position is invalid when its accuracy is negative or not a number, or when the
    ///   coordinate is not a real place. Such a fix is dropped.
    /// - The speed is kept only when the source says it is valid: a location source marks an
    ///   invalid speed with a negative number. Such a fix, and one whose speed is not a
    ///   number, has no speed, which the radar reads as "no speed yet", never as standing
    ///   still. The accuracy of the speed is not asked for: a simulated drive (the iOS
    ///   Simulator, a route file played by Xcode) reports its speed with none.
    public static func measured(
        latitude: Double,
        longitude: Double,
        horizontalAccuracyMeters: Double,
        speedMetersPerSecond: Double,
        timestamp: Date
    ) -> VehicleFix? {
        guard horizontalAccuracyMeters.isFinite, horizontalAccuracyMeters >= 0,
              GeoCoordinate.isValid(latitude: latitude, longitude: longitude) else { return nil }
        let speedIsValid = speedMetersPerSecond.isFinite && speedMetersPerSecond >= 0
        return VehicleFix(
            coordinate: GeoCoordinate(latitude: latitude, longitude: longitude),
            horizontalAccuracyMeters: horizontalAccuracyMeters,
            speedMetersPerSecond: speedIsValid ? speedMetersPerSecond : nil,
            timestamp: timestamp
        )
    }
}
