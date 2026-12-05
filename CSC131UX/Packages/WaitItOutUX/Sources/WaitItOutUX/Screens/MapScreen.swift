import MapKit
import SwiftUI

/// Map tab (step 0006). The From and To bar across the top shows the trip's start (home) and
/// destination (campus); with the team backend each row opens the backend's place search, so
/// both ends can be typed and picked. Built around the saved next campus trip: the next-trip card shows the
/// event, the ideal arrival, the read-only leave-home time, the test drive duration, and the
/// estimate's source and age. Home and campus appear as pins joined by a dashed
/// line labeled as a schematic connection, never a driving route, and the camera fits both.
/// An always-visible "Demo estimate" label sits in the From and To bar while the test provider
/// is in use, and a plain "Team backend" label takes its place while the team backend is (stage
/// S3). In the demo no location permission, routing, geocoding, or traffic data is
/// involved. With the live backend, a driving route the backend supplied replaces the dashed
/// line, drawn solid and labeled with its source; until one arrives, and whenever it cannot be
/// loaded, the dashed line and its schematic labels stay. The cards are plain SwiftUI, so the
/// trip summary stays when map tiles cannot load without a network connection. On an iPhone
/// in landscape, too short for a bar above and a panel below, both move into one scrolling
/// column beside the map.
///
/// **Directions.** The trip panel opens with the Directions card: from the start to the
/// destination, with Start Directions, so a trip needs no calendar, and an optional Add to
/// Calendar for leave-home times. On the team backend the start is the device's current
/// location unless a place was picked for it (`WaitItOutModel+StartLocation`); the position is
/// read when the Map is shown and when the app returns to the foreground, and the route is
/// drawn from there. Until a position is known no start pin, line or route is shown.
///
/// **Driving mode** (Traffic Radar contract, section 4.8). Start Directions starts a
/// trip: the same map turns into the driving map, with no other screen. The camera follows the
/// vehicle heading-up at a fixed driving zoom; the turn banner sits across the top, the small
/// vertical traffic light on the right edge under it, and the arrival bar across the bottom.
/// The route drawn is the radar's own (the answer its traffic and directions came with), in the
/// usual route colour, with the traffic ahead of the vehicle highlighted along it. The radar
/// runs on its own from the start of the trip, on a clock (`RadarClock`) that the root view runs
/// above the tabs, so the trip keeps going while another tab is shown. End stops the trip and
/// the Map frames home and campus again.
@MainActor
public struct MapScreen: View {
    let model: WaitItOutModel

    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cameraPosition: MapCameraPosition
    @State private var styleChoice: MapStyleChoice = .standard
    @State private var showsBothPlaces = true
    /// Where the user left the map after moving it, or `nil` while the camera is the app's own
    /// fit. While it is set no automatic fit runs. A turn between portrait and landscape builds
    /// the map again, and a user-positioned camera holds no region to start from, so this
    /// camera is given back to the new map.
    @State private var userCamera: MapCamera?
    /// The From and To bar's height with its padding, so the panel is sized to the room left.
    @State private var tripBarHeight: CGFloat = 0
    /// The From or To row whose place search is open (team backend).
    @State private var searchingRole: PlaceRole?
    /// The From or To row whose coordinate editor is open (Demo data mode).
    @State private var editingRole: PlaceRole?
    /// True while the trip's traffic scan details cover the driving map.
    @State private var showsScan = false
    /// True while the driving map's camera follows the vehicle. Moving the map stops it, and
    /// Re-center starts it again.
    @State private var followsVehicle = true
    /// The map camera's heading in degrees, so the route's vehicle keeps pointing along the
    /// road when the map is rotated.
    @State private var cameraHeading: Double = 0
    /// The route vehicle's side. With the `Spacing.xs` padding and its circle it is about 22
    /// points across at the default text size, the old circled car glyph's footprint, and it
    /// grows with Dynamic Type like that caption glyph did.
    @ScaledMetric(relativeTo: .caption) private var vehicleSide: CGFloat = 14
    /// Current instant from the injected clock, refreshed at each whole minute while the Map
    /// tab is on screen. `nil` until the first tick.
    @State private var now: Date?

    /// Public since step 0008 so the team can place this screen in its own tab bar.
    public init(model: WaitItOutModel) {
        self.model = model
        _cameraPosition = State(initialValue: Self.fittedCamera(for: model.places, route: model.routeState.geometry, fallback: model.sampleCampus, includesStart: !model.isStartPending))
    }

    /// The trip under way, or `nil` while there is none.
    private var driving: DrivingPresentation? {
        model.drivingPresentation
    }

    public var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let isShort = verticalSizeClass == .compact
                let isWide = proxy.size.width > proxy.size.height
                let driving = driving
                map
                    // A turn between portrait and landscape builds the map again, so it frames
                    // the pins into its new free area as at launch. Reusing the map instead,
                    // MapKit keeps the old center through the turn, and a fit applied during
                    // it can leave the pins under the cards or off screen. Keyed on the shape,
                    // not the size class, because an iPad turn keeps its size classes.
                    .id(isWide)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let driving {
                            drivingBanner(driving)
                        } else if !isShort {
                            topBar(maxHeight: proxy.size.height * Self.tripBarHeightFraction)
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if let driving {
                            drivingBar(driving)
                        } else if !isShort {
                            panel(maxHeight: Self.panelMaxHeight(height: proxy.size.height, tripBar: tripBarHeight))
                        }
                    }
                    .safeAreaInset(edge: .leading, spacing: 0) {
                        if isShort, driving == nil {
                            sideColumn(width: min(Self.sideColumnWidth, proxy.size.width * 0.5))
                        }
                    }
                    .onChange(of: isWide) { _, _ in
                        // The map was just built again for the turn; a map the user moved goes
                        // back to where they left it rather than to MapKit's default view of
                        // the world. While driving, the follow camera takes it from here, or the
                        // place the driver moved the map to stays until Re-center.
                        if let driving, followsVehicle {
                            follow(driving.camera, animated: false)
                        } else if let userCamera {
                            cameraPosition = .camera(userCamera)
                        }
                    }
            }
            // The search sheet's keyboard must not shrink the map underneath it: a camera fitted
            // into that smaller area would stay too far out once the keyboard is gone.
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .navigationTitle("Map")
            .toolbar(.hidden, for: .navigationBar)
            // A place picked in a sheet is framed again once the sheet is gone and the map has
            // its full size back. A sheet cancelled over a map the user moved leaves it alone.
            .sheet(item: $searchingRole, onDismiss: fitAfterSheet) { role in
                PlaceSearchView(model: model, role: role)
            }
            .sheet(item: $editingRole, onDismiss: fitAfterSheet) { role in
                PlaceEditorView(model: model, role: role)
            }
            // The trip's scan details: the radar scope, its source and the options. The trip
            // and its clock keep running under it.
            .sheet(isPresented: $showsScan) {
                TrafficRadarScreen(model: model)
            }
            .task {
                await runClock()
            }
            // The start follows the device: its position is read while the Map is shown.
            .onAppear {
                model.refreshStartLocation()
            }
            .onDisappear {
                model.stopLocatingStart()
            }
            // The radar's clock and the trip's app-activity hook live in `WaitItOutRootView`,
            // above the tabs, so a trip keeps running while another tab is shown.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    now = model.currentDate()
                    model.refreshDepartures()
                    model.refreshStartLocation()
                } else if phase == .background {
                    model.stopLocatingStart()
                }
            }
            .onChange(of: model.places) { _, places in
                guard model.drivingPresentation == nil else { return }
                fit(places)
            }
            .onChange(of: model.routeState.geometry) { _, _ in
                // A route that arrived or changed is brought into view whole, except while
                // driving, when the camera follows the vehicle.
                guard model.drivingPresentation == nil else { return }
                fit(model.places)
            }
            .onChange(of: model.drivingPresentation?.camera) { _, camera in
                guard followsVehicle else { return }
                follow(camera, animated: true)
            }
            .onChange(of: model.drivingPresentation == nil) { _, ended in
                if ended {
                    // The trip ended, by End or under the map (a data source change): the Map
                    // frames home and campus again.
                    showsScan = false
                    followsVehicle = true
                    fit(model.places)
                } else {
                    followsVehicle = true
                    follow(model.drivingPresentation?.camera, animated: false)
                }
            }
        }
    }

    /// After the place search or editor closes: a picked place already cleared `userCamera`
    /// with its own fit, so this frames it again with the map at full size; a cancel over a
    /// map the user moved changes nothing.
    private func fitAfterSheet() {
        guard userCamera == nil, model.drivingPresentation == nil else { return }
        fit(model.places)
    }

    /// The most of the height left under the From and To bar that the trip panel takes before
    /// it scrolls, so the map between them stays large enough to read.
    static let panelHeightFraction: CGFloat = 0.58
    /// The most of the screen's height the From and To bar takes before it scrolls, which only
    /// happens at the largest text sizes.
    static let tripBarHeightFraction: CGFloat = 0.4
    /// The landscape column's widest width; it never takes more than half the screen.
    static let sideColumnWidth: CGFloat = 360

    /// The trip panel's cap for a Map `height` points tall whose From and To bar takes
    /// `tripBar` points: a share of what is left, so the bar and the panel together never
    /// cover the map.
    static func panelMaxHeight(height: CGFloat, tripBar: CGFloat) -> CGFloat {
        max(0, height - tripBar) * panelHeightFraction
    }

    /// A From or To row was tapped: the backend's place search with the team backend, the
    /// coordinate editor otherwise (the Demo data mode looks nothing up).
    private func edit(_ role: PlaceRole) {
        if model.canSearchPlaces {
            searchingRole = role
        } else {
            editingRole = role
        }
    }

    /// Starts a trip: the radar's session, which the driving map shows at once. The simulated
    /// drive of the Demo data mode starts moving by itself, so nothing else needs a touch.
    private func startTrip() {
        followsVehicle = true
        model.openRadar()
        model.startRadarSimulation()
    }

    /// Ends the trip: the radar's session closes, and the Map frames home and campus again.
    private func endTrip() {
        model.closeRadar()
    }

    /// Points the camera where the driving map follows the vehicle. On a real drive, updated
    /// once a second, it glides linearly over that second; the simulated drive updates ten
    /// times a second and MapKit restarts an animation on every change, which would leave the
    /// camera behind a fast simulated vehicle, so it moves there at once. At once as well when
    /// `animated` is false or Reduce Motion is on.
    private func follow(_ camera: DrivingCamera?, animated: Bool) {
        guard let camera else { return }
        let position = MapCameraPosition.camera(MapCamera(
            centerCoordinate: camera.center.locationCoordinate,
            distance: camera.distanceMeters,
            heading: camera.heading,
            pitch: camera.pitch
        ))
        userCamera = nil
        if animated, !reduceMotion, model.radarPresentation?.mode == .live {
            withAnimation(.linear(duration: RadarClock.liveTickSeconds)) {
                cameraPosition = position
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                cameraPosition = position
            }
        }
    }

    private var map: some View {
        let home = model.places.home
        let campus = model.places.campus
        // A solid line is drawn only for a route a provider supplied. In every other state the
        // dashed straight line keeps its schematic label: a straight line is never a route.
        let route = model.routeState.geometry
        let driving = driving
        // The route coloured by the traffic that came with it, or nothing while that is not
        // known, when the line keeps its usual colour. Follows the minute tick, so a report that
        // goes out of date stops colouring the line.
        let stretches = model.routeLineStretches(at: now ?? model.currentDate())
        return Map(position: $cameraPosition, interactionModes: .all) {
            if let driving {
                drivingContent(driving, home: home, campus: campus, mapRoute: route)
            } else if model.isStartPending {
                // No start yet: only the destination, and nothing joining it to the old start.
                Marker("\(PlaceRole.campus.title): \(campus.name)", systemImage: PlaceRole.campus.systemImage, coordinate: campus.coordinate.locationCoordinate)
                    .tint(MapPinStyle.color(for: .campus))
            } else {
                startMarker(home)
                Marker("\(PlaceRole.campus.title): \(campus.name)", systemImage: PlaceRole.campus.systemImage, coordinate: campus.coordinate.locationCoordinate)
                    .tint(MapPinStyle.color(for: .campus))
                if let route {
                    // Keyed on the path: MapKit can keep drawing an earlier polyline when only
                    // its coordinates change, which left the old route on screen after the
                    // start moved. A new path is a new line.
                    if stretches.isEmpty {
                        ForEach([route.points], id: \.self) { points in
                            MapPolyline(coordinates: points.map(\.locationCoordinate))
                                .stroke(Color.accentColor, lineWidth: 4)
                        }
                    } else {
                        // A dark casing under the traffic colours keeps yellow readable on the
                        // light map tiles; the stretches never overlap except where zones touch,
                        // and the heavier is drawn last.
                        ForEach([route.points], id: \.self) { points in
                            MapPolyline(coordinates: points.map(\.locationCoordinate))
                                .stroke(Color.black.opacity(0.45), style: StrokeStyle(lineWidth: Self.trafficLineWidth + 2.5, lineCap: .round, lineJoin: .round))
                        }
                        ForEach(stretches) { stretch in
                            MapPolyline(coordinates: stretch.coordinates.map(\.locationCoordinate))
                                .stroke(stretch.tone.tint.color, style: StrokeStyle(lineWidth: Self.trafficLineWidth, lineCap: .round, lineJoin: .round))
                        }
                    }
                    Annotation(MapRouteText.annotation(for: route), coordinate: (route.middlePoint ?? home.coordinate.midpoint(to: campus.coordinate)).locationCoordinate, anchor: .center) {
                        // The supplied vehicle art faces north; it is turned to the road's
                        // direction at the middle point, less the camera's own rotation.
                        vehicleImage(rotation: RouteHeading.screenRotation(bearing: RouteHeading.middleBearing(of: route.points), cameraHeading: cameraHeading))
                    }
                } else {
                    ForEach([[home.coordinate, campus.coordinate]], id: \.self) { ends in
                        MapPolyline(coordinates: ends.map(\.locationCoordinate), contourStyle: .straight)
                            .stroke(Color.secondary, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 8]))
                    }
                    Annotation("Schematic line, not a route", coordinate: home.coordinate.midpoint(to: campus.coordinate).locationCoordinate, anchor: .center) {
                        Image(systemName: "line.diagonal")
                            .font(.caption.weight(.bold))
                            .padding(Spacing.xs)
                            .background(.thinMaterial, in: Circle())
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .mapStyle(styleChoice.mapStyle)
        .onGeometryChange(for: MapFreeArea.self) { proxy in
            MapFreeArea(size: proxy.size, insets: proxy.safeAreaInsets)
        } action: { _ in
            // The free area between the cards changed shape: a rotation (which moves the bar
            // and the panel in several layout passes) or a card growing or shrinking. A camera
            // framed for the old area would leave the pins under the cards or off screen, so
            // while it is still the app's own fit it follows; once the user has moved the map,
            // it stays where they put it. While driving the follow camera is in charge.
            guard model.drivingPresentation == nil, userCamera == nil, !cameraPosition.positionedByUser else { return }
            fit(model.places)
        }
        .mapControls {
            // While driving the map turns with the road, and the turn banner says where to go;
            // the compass would sit where the traffic light is, so it is left out then.
            if driving == nil {
                MapCompass()
            }
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            let visible = Self.coordinateRegion(context.region)
            // While the start is pending only the destination is drawn, so only it counts.
            showsBothPlaces = (model.isStartPending || visible.contains(home.coordinate)) && visible.contains(campus.coordinate)
            cameraHeading = context.camera.heading
            if cameraPosition.positionedByUser {
                userCamera = context.camera
                if model.drivingPresentation != nil {
                    // The driver moved the map: it stays where they put it until Re-center.
                    followsVehicle = false
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.mapView)
        .accessibilityLabel(driving.map(drivingMapDescription) ?? (model.isStartPending ? MapRouteText.pendingStartMapDescription(destination: campus.name) : nil) ?? "Map with \(PlaceRole.home.title.lowercased()) \(home.name) and \(PlaceRole.campus.title.lowercased()) \(campus.name), \(MapRouteText.mapLineDescription(for: model.routeState, coloring: model.routeLineSpokenSummary(at: now ?? model.currentDate())))")
        // After the map's own label, so the light and Re-center stay elements of their own
        // for VoiceOver rather than being read as part of the map.
        .overlay(alignment: .topTrailing) {
            if let driving {
                drivingSideColumn(driving)
            }
        }
    }

    /// The start's pin: "Current Location" with the location glyph while the start is the
    /// device's position, the saved place otherwise.
    /// While driving (`isDriving`) a start read from the device is labeled "Start", since the
    /// vehicle marker is where the device is now.
    private func startMarker(_ home: CommutePlace, isDriving: Bool = false) -> some MapContent {
        let isLocation = model.usesCurrentLocationStart && model.startIsCurrentLocation
        let title: String
        if isLocation {
            title = isDriving ? "Start" : WaitItOutModel.currentLocationName
        } else {
            title = "\(PlaceRole.home.title): \(home.name)"
        }
        return Marker(
            title,
            systemImage: isLocation && !isDriving ? "location.fill" : PlaceRole.home.systemImage,
            coordinate: home.coordinate.locationCoordinate
        )
        .tint(MapPinStyle.color(for: .home))
    }

    /// The vehicle art, which faces north, turned by `rotation` degrees on a small disc.
    private func vehicleImage(rotation: Double) -> some View {
        Image("Vehicle", bundle: .module)
            .resizable()
            .scaledToFit()
            .frame(width: vehicleSide, height: vehicleSide)
            .rotationEffect(.degrees(rotation))
            .padding(Spacing.xs)
            .background(.thinMaterial, in: Circle())
            .accessibilityHidden(true)
    }

    // MARK: Driving mode

    /// The driving map's content: the route in its usual colour, the part behind the vehicle
    /// in gray, the traffic highlights ahead of it along the road, the vehicle, and the trip's
    /// ends. The route is the radar's own once the vehicle is placed on it; until then the
    /// Map's route stays, with no highlight and no vehicle, since nothing may suggest where the
    /// vehicle is.
    @MapContentBuilder
    private func drivingContent(_ driving: DrivingPresentation, home: CommutePlace, campus: CommutePlace, mapRoute: RouteGeometry?) -> some MapContent {
        let lineStyle = StrokeStyle(lineWidth: Self.drivingLineWidth, lineCap: .round, lineJoin: .round)
        if let route = driving.route {
            let progress = driving.radar.progressMiles
            MapPolyline(coordinates: route.points(fromMile: 0, toMile: progress).map(\.coordinate.locationCoordinate))
                .stroke(Color.gray.opacity(0.7), style: lineStyle)
            // The route ahead in pieces that never overlap: its usual colour where no
            // highlight covers it, and the highlights, so drawing order cannot hide one.
            ForEach(driving.usualRouteAhead.indices, id: \.self) { index in
                MapPolyline(coordinates: driving.usualRouteAhead[index].map(\.locationCoordinate))
                    .stroke(Color.accentColor, style: lineStyle)
            }
            ForEach(driving.highlights) { highlight in
                MapPolyline(coordinates: highlight.coordinates.map(\.locationCoordinate))
                    .stroke(highlight.tone.tint.color, style: lineStyle)
            }
            if driving.radar.isSimulation, let end = route.points.last {
                Marker("Simulated destination", systemImage: "flag.checkered", coordinate: end.locationCoordinate)
                    .tint(PrototypeColor.demo)
            }
        } else if let mapRoute {
            ForEach([mapRoute.points], id: \.self) { points in
                MapPolyline(coordinates: points.map(\.locationCoordinate))
                    .stroke(Color.accentColor, style: lineStyle)
            }
        }
        if !driving.radar.isSimulation {
            if !model.isStartPending {
                startMarker(home, isDriving: true)
            }
            Marker("\(PlaceRole.campus.title): \(campus.name)", systemImage: PlaceRole.campus.systemImage, coordinate: campus.coordinate.locationCoordinate)
                .tint(MapPinStyle.color(for: .campus))
        }
        if let vehicle = driving.vehicle {
            Annotation("", coordinate: vehicle.coordinate.locationCoordinate, anchor: .center) {
                // Heading-up while following, so the arrow points up the screen; once the
                // driver moved the map it turns with the road, less the camera's rotation.
                drivingVehicleMarker(rotation: followsVehicle ? 0 : RouteHeading.screenRotation(bearing: vehicle.heading, cameraHeading: cameraHeading))
            }
        }
    }

    /// The overview route's line width while it is coloured by traffic, a little wider than
    /// the usual line so the colours read at a glance.
    static let trafficLineWidth: CGFloat = 5

    /// The route's line width while driving.
    static let drivingLineWidth: CGFloat = 7

    /// The vehicle while driving: the app's vehicle art, which faces north, on a white disc,
    /// larger than the overview's.
    private func drivingVehicleMarker(rotation: Double) -> some View {
        Image("Vehicle", bundle: .module)
            .resizable()
            .scaledToFit()
            .frame(width: 34, height: 34)
            .rotationEffect(.degrees(rotation))
            .padding(5)
            .background(Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 3, y: 1))
            .accessibilityLabel("Your vehicle on the route")
            .accessibilityIdentifier(AccessibilityID.drivingVehicle)
    }

    /// The turn banner across the top of the driving map.
    private func drivingBanner(_ driving: DrivingPresentation) -> some View {
        DrivingTurnBanner(instruction: driving.instruction, waitingText: driving.waitingText)
            .frame(maxWidth: 560)
            .padding(.horizontal, Spacing.md)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.sm)
            .frame(maxWidth: .infinity)
    }

    /// The arrival bar across the bottom of the driving map.
    private func drivingBar(_ driving: DrivingPresentation) -> some View {
        DrivingBottomBar(
            presentation: driving,
            timeText: { Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: model.weekCalculator.calendar.timeZone).format($0) },
            onScan: { showsScan = true },
            onEnd: { endTrip() }
        )
        .frame(maxWidth: 560)
        .padding(.horizontal, Spacing.md)
        .padding(.bottom, Spacing.sm)
    }

    /// The right edge under the turn banner: the small traffic light with its two lines, and
    /// Re-center once the driver has moved the map.
    private func drivingSideColumn(_ driving: DrivingPresentation) -> some View {
        VStack(alignment: .trailing, spacing: Spacing.sm) {
            DrivingLightCard(light: driving.light)
            if !followsVehicle, driving.camera != nil {
                Button {
                    followsVehicle = true
                    follow(driving.camera, animated: false)
                } label: {
                    Label("Re-center", systemImage: "location.north.line.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, Spacing.md)
                        .frame(minHeight: 44)
                        .background(.thinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Follows your vehicle again")
                .accessibilityIdentifier(AccessibilityID.drivingRecenter)
            }
        }
        .padding(.trailing, Spacing.sm)
        .padding(.top, Spacing.xs)
    }

    /// The map's spoken description while driving.
    private func drivingMapDescription(_ driving: DrivingPresentation) -> String {
        let label = driving.dataLabel.map { " \($0)." } ?? ""
        return "Driving map. \(driving.light.accessibilityLabel)\(label)"
    }

    private var tripBar: some View {
        MapTripBar(model: model, styleChoice: $styleChoice) { role in
            edit(role)
        }
    }

    /// The From and To bar above the map, as tall as it needs up to `maxHeight`, scrolling
    /// beyond that, which only the largest accessibility text sizes need. The padding is inside
    /// the scroll view so the bar's shadow is not cut off.
    private func topBar(maxHeight: CGFloat) -> some View {
        CappedScrollView(maxHeight: maxHeight) {
            tripBar
                .frame(maxWidth: 560)
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.md)
                .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            tripBarHeight = height
        }
    }

    /// The trip panel: the next trip, then the route, in one floating card. As tall as it
    /// needs up to `maxHeight`, so the map stays visible; it scrolls inside the card when
    /// larger, for example at accessibility text sizes.
    private func panel(maxHeight: CGFloat) -> some View {
        CappedScrollView(maxHeight: maxHeight) {
            panelContent
        }
        .floatingCard()
        .frame(maxWidth: 560)
        .padding(.horizontal, Spacing.md)
        .padding(.bottom, Spacing.sm)
    }

    /// iPhone landscape: the From and To bar and the trip panel in one column beside the map,
    /// scrolling together, since the screen is too short for one above and one below.
    private func sideColumn(width: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: Spacing.sm) {
                tripBar
                panelContent
                    .floatingCard()
            }
            .padding(Spacing.sm)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: width)
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            DirectionsCard(model: model, onStart: model.radarAvailability.canOpen ? { startTrip() } : nil)
            Divider()
            NextTripCard(
                model: model,
                now: now ?? model.currentDate(),
                formatter: OccurrenceFormatter(calculator: model.weekCalculator, locale: locale)
            )
            Divider()
            MapPlacesCard(model: model, showsBothPlaces: showsBothPlaces, now: now ?? model.currentDate()) {
                fit(model.places)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fit(_ places: CommutePlaces) {
        let fitted = Self.reapplied(Self.fittedCamera(for: places, route: model.routeState.geometry, fallback: model.sampleCampus, includesStart: !model.isStartPending), over: cameraPosition)
        withAnimation {
            cameraPosition = fitted
        }
        userCamera = nil
        showsBothPlaces = true
    }

    /// `fitted`, or when it equals `current` the same region with a span larger by one part in
    /// a million. An equal camera position is dropped as no change, so without this a fit
    /// after the map's free area changed shape (a rotation, the bar or the panel resizing)
    /// would keep the camera framed for the old area. The difference is far below a pixel.
    static func reapplied(_ fitted: MapCameraPosition, over current: MapCameraPosition) -> MapCameraPosition {
        guard fitted == current, let region = fitted.region else { return fitted }
        let factor = 1 + 1e-6
        return .region(MKCoordinateRegion(
            center: region.center,
            span: MKCoordinateSpan(latitudeDelta: region.span.latitudeDelta * factor, longitudeDelta: region.span.longitudeDelta * factor)
        ))
    }

    /// Refreshes `now` at each whole minute and re-plans leave-home times, which starts a
    /// calculation for any occurrence that entered the horizon and refreshes stale estimates.
    /// It also asks for the route again once its traffic reading is older than
    /// `TrafficReading.lifetime` (`refreshTrafficIfDue(at:)`).
    /// Cancelled when the tab is hidden, so nothing ticks in the background.
    @MainActor
    private func runClock() async {
        while !Task.isCancelled {
            let instant = model.currentDate()
            now = instant
            model.refreshDepartures()
            model.refreshTrafficIfDue(at: instant)
            let second = model.weekCalculator.calendar.component(.second, from: instant)
            do {
                try await Task.sleep(for: .seconds(max(1, 60 - second)))
            } catch {
                return
            }
        }
    }

    /// The camera that fits home and campus and, when a driving route is shown, every point of
    /// it (`MapCameraFit`), or the sample campus when no region can be formed. Without
    /// `includesStart` (a start still being located) only the destination and route are fitted.
    static func fittedCamera(for places: CommutePlaces, route: RouteGeometry? = nil, fallback: SampleLocation, includesStart: Bool = true) -> MapCameraPosition {
        let ends = includesStart ? [places.home.coordinate, places.campus.coordinate] : [places.campus.coordinate]
        guard let region = MapCameraFit.region(fitting: ends + (route?.points ?? [])) else {
            return .region(MKCoordinateRegion(center: fallback.coordinate, latitudinalMeters: 1_600, longitudinalMeters: 1_600))
        }
        return .region(MKCoordinateRegion(
            center: region.center.locationCoordinate,
            span: MKCoordinateSpan(latitudeDelta: region.latitudeDelta, longitudeDelta: region.longitudeDelta)
        ))
    }

    static func coordinateRegion(_ region: MKCoordinateRegion) -> CoordinateRegion {
        CoordinateRegion(
            center: GeoCoordinate(latitude: region.center.latitude, longitude: region.center.longitude),
            latitudeDelta: region.span.latitudeDelta,
            longitudeDelta: region.span.longitudeDelta
        )
    }
}

/// Equatable wrapper so a picker can drive `MapStyle`, which is not itself Equatable.
enum MapStyleChoice: String, CaseIterable, Identifiable {
    case standard
    case hybrid
    case imagery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .hybrid: return "Hybrid"
        case .imagery: return "Satellite"
        }
    }

    var systemImage: String {
        switch self {
        case .standard: return "map"
        case .hybrid: return "map.fill"
        case .imagery: return "globe.americas.fill"
        }
    }

    var mapStyle: MapStyle {
        switch self {
        case .standard: return .standard(elevation: .flat)
        case .hybrid: return .hybrid
        case .imagery: return .imagery
        }
    }
}

#Preview("Map - empty schedule") {
    MapScreen(model: .preview())
}

#Preview("Map - next trip, sample schedule") {
    MapScreen(model: .preview(activities: WaitItOutModel.previewSampleActivities()))
}

#Preview("Map - Slow scenario") {
    MapScreen(model: .preview(activities: WaitItOutModel.previewSampleActivities(), commute: .init(scenario: .slow)))
}

#Preview("Map - Unavailable scenario") {
    MapScreen(model: .preview(activities: WaitItOutModel.previewSampleActivities(), commute: .init(scenario: .unavailable)))
}

#Preview("Map - estimate failed") {
    MapScreen(model: .preview(activities: WaitItOutModel.previewSampleActivities(), commute: .init(scenario: .error)))
}

#Preview("Map - live data, monitored trip") {
    MapScreen(model: .previewLive(initialTab: .map))
}

#Preview("Map - large text") {
    MapScreen(model: .preview(activities: WaitItOutModel.previewSampleActivities()))
        .environment(\.dynamicTypeSize, .accessibility3)
}

/// Its content at the content's own height, up to `maxHeight`, and a scroll view beyond that.
/// A `frame(maxHeight:)` would not do: it stretches to the cap even around a shorter content,
/// which would push the Map's bar down and shrink the map.
@MainActor
private struct CappedScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content

    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content()
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    contentHeight = height
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: max(0, min(contentHeight, maxHeight)))
    }
}

/// The map's size and the insets of its free area, which a camera fit depends on.
private struct MapFreeArea: Equatable {
    let size: CGSize
    let insets: EdgeInsets
}
