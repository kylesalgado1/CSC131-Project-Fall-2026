import XCTest
@testable import WaitItOutUX

/// What the app says about the device's location once the host gives the Traffic Radar a
/// location source, and the rule the host's adapter builds its position fixes with.
///
/// The app used to say, truthfully, that no device location is used. With a location source
/// that is true only in the Demo data mode and in a build without one. Everywhere else the
/// four sentences that made the claim say instead how the location is used: a Current Location
/// start is sent to the team backend as the route's origin, and the moving position during a
/// trip only places the vehicle on the route, on this device, and is never sent. The Demo wording and the
/// wording of a build without a location source are pinned unchanged by the older tests.
///
/// No location source and no network are used. Fixture clock: Mon 2026-10-26 07:00 PDT.
@MainActor
final class RadarLocationDisclosureTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 0)
    private let info = PrototypeInfo(appName: "Test", version: "1", build: "1")

    private let sentence = "Device location is used in two ways: when the trip starts at Current Location, that starting point is sent to the team backend as the origin of the route, the leave-home times and any monitored trip, like any other start; while a trip is under way, the moving position only places the vehicle on the route, on this device, and is never sent."

    /// The claims that are false once the radar reads a position.
    private let staleClaims = ["no device location", "No device location", "No location permission", "never read"]

    private func routes() -> ScriptedTrafficRouteProvider {
        let start = self.start
        return ScriptedTrafficRouteProvider { _, _ in
            RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: start))
        }
    }

    // MARK: The one sentence

    func testTheLocationSentenceSaysWhenWhereWhatForAndThatNothingIsSent() {
        XCTAssertEqual(DataSourceWording.vehicleLocationSentence, sentence)
        let lowered = sentence.lowercased()
        for word in ["collision", "obstacle", "safe", "detect", "warn", "protect"] {
            XCTAssertFalse(lowered.contains(word), "The radar is a congestion awareness aid, nothing more: \(word)")
        }
    }

    // MARK: When the flag is true

    func testOnlyALiveRadarWithARouteAndALocationSourceLocatesTheVehicle() async throws {
        let clock = ManualWallClock(start)
        let located = RadarModelFixtures.makeLiveModel(clock: clock, routes: routes(), locator: ScriptedVehicleLocator())
        await located.loadPreferences()
        await located.waitForRoute()
        XCTAssertEqual(located.radarAvailability, .live)
        XCTAssertTrue(located.radarLocatesVehicle)

        located.setDataMode(.demo)
        XCTAssertFalse(located.radarLocatesVehicle, "The Demo data mode runs the simulated drive and reads no position")
        located.setDataMode(.live)
        XCTAssertTrue(located.radarLocatesVehicle)
        await located.waitForRoute()

        let withoutLocator = RadarModelFixtures.makeLiveModel(clock: clock, routes: routes(), locator: nil)
        XCTAssertFalse(withoutLocator.radarLocatesVehicle, "A build without a location source reads none")

        let withoutRoutes = RadarModelFixtures.makeLiveModel(clock: clock, routes: nil, locator: ScriptedVehicleLocator())
        XCTAssertFalse(withoutRoutes.radarLocatesVehicle, "A radar that cannot open never asks for the location")

        let standalone = RadarModelFixtures.makeDemoModel(clock: clock, locator: ScriptedVehicleLocator())
        XCTAssertFalse(standalone.radarLocatesVehicle, "The standalone demo reads no position even when handed a source")
    }

    func testTheFlagDoesNotStartTheLocationSource() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = RadarModelFixtures.makeLiveModel(clock: clock, routes: routes(), locator: locator)
        await model.loadPreferences()
        await model.waitForRoute()
        XCTAssertTrue(model.radarLocatesVehicle)
        XCTAssertEqual(locator.startCount, 0, "Wording about the location asks the driver for nothing")
        XCTAssertFalse(model.isRadarOpen)
    }

    // MARK: Prototype information

    func testThePrototypeInformationSaysHowTheLocationIsUsed() {
        let typed = info.dataDisclosure(usesLiveBackend: true, searchesPlaces: false, locatesVehicle: true)
        XCTAssertEqual(typed, "Leave-home times, and the Map's driving route when the server provides one, come from the team backend over the network. Each recommendation names the traffic source the backend reported, and live traffic is claimed only when the backend had it. Home and campus are coordinates typed from the Map; no address lookup or account is used. Device location is used in two ways: when the trip starts at Current Location, that starting point is sent to the team backend as the origin of the route, the leave-home times and any monitored trip, like any other start; while a trip is under way, the moving position only places the vehicle on the route, on this device, and is never sent. Notification permission is asked for only when you turn leave-home reminders on or choose Allow Notifications. Sample activities and sample locations stay labeled SAMPLE.")

        let searching = info.dataDisclosure(usesLiveBackend: true, searchesPlaces: true, locatesVehicle: true)
        XCTAssertEqual(searching, "Leave-home times, and the Map's driving route when the server provides one, come from the team backend over the network. Each recommendation names the traffic source the backend reported, and live traffic is claimed only when the backend had it. Home and campus are set from the Map: picked from the team backend's place search, which receives the text typed there, or typed as coordinates; no account is used. Device location is used in two ways: when the trip starts at Current Location, that starting point is sent to the team backend as the origin of the route, the leave-home times and any monitored trip, like any other start; while a trip is under way, the moving position only places the vehicle on the route, on this device, and is never sent. Notification permission is asked for only when you turn leave-home reminders on or choose Allow Notifications. Sample activities and sample locations stay labeled SAMPLE.")

        for text in [typed, searching] {
            for claim in staleClaims {
                XCTAssertFalse(text.contains(claim), "\(claim): \(text)")
            }
        }
        // The Demo text is the prototype's own whatever the host composed: the Demo data
        // mode runs the simulated drive and reads no position.
        XCTAssertEqual(info.dataDisclosure(usesLiveBackend: false, searchesPlaces: true, locatesVehicle: true), info.dataDisclosure)
        XCTAssertTrue(info.dataDisclosure.contains("device location"), "The Demo text still says that none is used")
        // A build without a location source keeps the earlier sentence.
        XCTAssertEqual(
            info.dataDisclosure(usesLiveBackend: true, searchesPlaces: true, locatesVehicle: false),
            info.dataDisclosure(usesLiveBackend: true, searchesPlaces: true)
        )
        XCTAssertTrue(info.dataDisclosure(usesLiveBackend: true).contains("no device location"))
    }

    // MARK: The Map's status line

    func testTheMapStatusSaysThePinsAreNotThePositionAndHowTheLocationIsUsed() {
        let withRoute = MapRouteText.status(showsBothPlaces: true, usesLiveBackend: true, route: .route(TestBackend.route()), locatesVehicle: true)
        XCTAssertEqual(withRoute, "Home and campus are both in view. Pins are the start and destination shown in the From and To bar, not your live position. Device location is used in two ways: when the trip starts at Current Location, that starting point is sent to the team backend as the origin of the route, the leave-home times and any monitored trip, like any other start; while a trip is under way, the moving position only places the vehicle on the route, on this device, and is never sent. Leave-home times and the driving route come from the team backend over the network. Map tiles need a network connection too.")

        let states: [RouteState] = [.schematic, .loading, .unavailable, .route(TestBackend.route())]
        for state in states {
            for showsBoth in [true, false] {
                let located = MapRouteText.status(showsBothPlaces: showsBoth, usesLiveBackend: true, route: state, locatesVehicle: true)
                XCTAssertTrue(located.contains("not your live position. " + sentence + " "), located)
                for claim in staleClaims {
                    XCTAssertFalse(located.contains(claim), "\(claim): \(located)")
                }
                // Only the sentence about the pins differs from a build without a location source.
                let plain = MapRouteText.status(showsBothPlaces: showsBoth, usesLiveBackend: true, route: state)
                XCTAssertEqual(
                    located.replacingOccurrences(of: "start and destination shown in the From and To bar, not your live position. " + sentence + " ", with: "home and campus shown in the From and To bar; no device location is used. "),
                    plain
                )
                // The Demo text is the prototype's own, with or without a location source.
                XCTAssertEqual(
                    MapRouteText.status(showsBothPlaces: showsBoth, usesLiveBackend: false, route: state, locatesVehicle: true),
                    MapRouteText.status(showsBothPlaces: showsBoth, usesLiveBackend: false, route: state)
                )
            }
        }
    }

    // MARK: What is sent

    func testTheDataSourceFooterNoLongerSaysTheLocationIsNeverRead() {
        let recommendations = MonitoringText.dataSentFooter(remindersEnabled: false, locatesVehicle: true)
        XCTAssertEqual(recommendations, "For a recommendation the app sends the home and campus coordinates and your ideal arrival to the team backend. There is no account. Device location is used in two ways: when the trip starts at Current Location, that starting point is sent to the team backend as the origin of the route, the leave-home times and any monitored trip, like any other start; while a trip is under way, the moving position only places the vehicle on the route, on this device, and is never sent.")

        let alerts = MonitoringText.dataSentFooter(remindersEnabled: true, locatesVehicle: true)
        XCTAssertTrue(alerts.hasSuffix(" There is no account. " + sentence), alerts)
        XCTAssertTrue(alerts.contains("this device's push token"), alerts)

        let footer = DataSourceWording.footer(usesLiveBackend: true, remindersEnabled: false, monitorsTrips: true, hasDefaultAddress: true, searchesPlaces: true, locatesVehicle: true)
        XCTAssertEqual(footer, "For a recommendation the app sends the home and campus coordinates and your ideal arrival to the team backend. There is no account. Device location is used in two ways: when the trip starts at Current Location, that starting point is sent to the team backend as the origin of the route, the leave-home times and any monitored trip, like any other start; while a trip is under way, the moving position only places the vehicle on the route, on this device, and is never sent. The Map's driving route is requested with the same two coordinates. Searching for a place from the Map's From and To bar sends the text typed there, cut to 100 characters, and the coordinates of the trip's other end, so nearby places come first. Leave the server address empty to use this app's built-in address.")
        for text in [recommendations, alerts, footer] {
            for claim in staleClaims {
                XCTAssertFalse(text.contains(claim), "\(claim): \(text)")
            }
        }
        // The route is still asked for the two places only, never for the vehicle's position.
        XCTAssertTrue(footer.contains("requested with the same two coordinates"), footer)

        // The Demo data mode sends nothing and reads no position, whatever the host composed.
        XCTAssertEqual(
            DataSourceWording.footer(usesLiveBackend: false, remindersEnabled: false, monitorsTrips: true, hasDefaultAddress: true, locatesVehicle: true),
            DataSourceWording.footer(usesLiveBackend: false, remindersEnabled: false, monitorsTrips: true, hasDefaultAddress: true)
        )
        // A build without a location source keeps the earlier sentence.
        XCTAssertTrue(MonitoringText.dataSentFooter(remindersEnabled: false).hasSuffix("There is no account, and your location is never read."))
    }

    // MARK: The place editor

    func testThePlaceEditorNoLongerSaysNoLocationPermissionIsUsed() {
        XCTAssertEqual(
            DataSourceWording.coordinateEntryNote(usesLiveBackend: true, searchesPlaces: true, locatesVehicle: true),
            "A place entered here is used as typed and never moved to your location. The start follows your location only when Current Location is chosen in the place search; the traffic radar's position while driving stays on this device. To find a place by name or address instead, cancel to go back to the place search. With live data the coordinates are sent to the team backend to plan your trips."
        )
        XCTAssertEqual(
            DataSourceWording.coordinateEntryNote(usesLiveBackend: true, searchesPlaces: false, locatesVehicle: true),
            "A place entered here is used as typed and never moved to your location. The start follows your location only when Current Location is chosen in the place search; the traffic radar's position while driving stays on this device. With live data the coordinates are sent to the team backend to plan your trips."
        )
        XCTAssertEqual(
            DataSourceWording.coordinateEntryNote(usesLiveBackend: false, searchesPlaces: true, locatesVehicle: true),
            "No location permission, address search, or network lookup is used.",
            "The Demo data mode asks for no location permission"
        )
    }

    // MARK: Position fixes from a location source

    func testAMeasuredFixKeepsThePositionTheAccuracyTheSpeedAndTheTime() throws {
        let fix = try XCTUnwrap(VehicleFix.measured(
            latitude: 38.5,
            longitude: -121.4,
            horizontalAccuracyMeters: 8,
            speedMetersPerSecond: 13.4,
            timestamp: start
        ))
        XCTAssertEqual(fix.coordinate, GeoCoordinate(latitude: 38.5, longitude: -121.4))
        XCTAssertEqual(fix.horizontalAccuracyMeters, 8)
        XCTAssertEqual(fix.speedMetersPerSecond, 13.4)
        XCTAssertEqual(fix.timestamp, start)
        XCTAssertTrue(fix.isValid)
        XCTAssertEqual(try XCTUnwrap(fix.speedMph), 13.4 * VehicleTracker.mphPerMeterPerSecond, accuracy: 0.000_001)
    }

    // MARK: The access a location source reports

    func testAllowedAccessToAnApproximateLocationOnlyIsReportedAsApproximate() {
        XCTAssertEqual(VehicleLocationAuthorization.authorized.reported(isPrecise: true), .authorized)
        XCTAssertEqual(VehicleLocationAuthorization.authorized.reported(isPrecise: false), .approximate, "Precise Location off is never reported as plain access")
        // Precision says nothing while access is not allowed: every other access stays as it is.
        for access in VehicleLocationAuthorization.allCases where access != .authorized {
            XCTAssertEqual(access.reported(isPrecise: true), access)
            XCTAssertEqual(access.reported(isPrecise: false), access)
        }
        XCTAssertTrue(VehicleLocationAuthorization.authorized.reported(isPrecise: false).isApproximate)
        XCTAssertFalse(VehicleLocationAuthorization.authorized.reported(isPrecise: false).isRefused)
    }

    func testAnInvalidPositionIsDropped() {
        func measured(latitude: Double = 38.5, longitude: Double = -121.4, accuracy: Double) -> VehicleFix? {
            VehicleFix.measured(
                latitude: latitude,
                longitude: longitude,
                horizontalAccuracyMeters: accuracy,
                speedMetersPerSecond: 10,
                timestamp: start
            )
        }
        XCTAssertNil(measured(accuracy: -1), "A location source marks an invalid position with a negative accuracy")
        XCTAssertNil(measured(accuracy: .nan))
        XCTAssertNil(measured(accuracy: .infinity))
        XCTAssertNil(measured(latitude: 91, accuracy: 5))
        XCTAssertNil(measured(longitude: -181, accuracy: 5))
        XCTAssertNil(measured(latitude: .nan, accuracy: 5))
        XCTAssertNotNil(measured(accuracy: 0), "An exact position is valid")
        // A weak fix is not invalid: the tracker has to see it to report a weak signal.
        XCTAssertEqual(measured(accuracy: 2_500)?.horizontalAccuracyMeters, 2_500)
    }

    func testTheSpeedIsKeptOnlyWhenTheSourceSaysItIsValid() throws {
        func speed(_ speed: Double) throws -> VehicleFix {
            try XCTUnwrap(VehicleFix.measured(
                latitude: 38.5,
                longitude: -121.4,
                horizontalAccuracyMeters: 5,
                speedMetersPerSecond: speed,
                timestamp: start
            ), "A fix without a usable speed is still a position")
        }
        XCTAssertEqual(try speed(12).speedMetersPerSecond, 12)
        XCTAssertEqual(try speed(0).speedMetersPerSecond, 0, "Standing still is a valid speed")
        XCTAssertNil(try speed(-1).speedMetersPerSecond, "A negative speed is the source's word for no speed")
        XCTAssertNil(try speed(-1).speedMph)
        XCTAssertNil(try speed(.nan).speedMetersPerSecond)
        XCTAssertNil(try speed(.infinity).speedMetersPerSecond)
    }
}
