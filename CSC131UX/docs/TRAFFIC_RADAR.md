# Traffic Awareness Radar

The while-driving half of WAIT IT OUT. Smart Departure answers "when should I leave"; the radar
answers "what is ahead of me on this route". It shows a horizontal three-light traffic light,
the road with the nearest congestion, how far ahead it is and how long it adds, and a
forward-facing radar that draws the route ahead with its congested stretches.

In the SwiftUI app the radar runs on the Map itself. Start on the Map turns it into the driving
map (section 4.8): a turn banner, the route with the traffic ahead highlighted along it, a
small vertical traffic light and an arrival bar. The horizontal light, the words and the
forward-facing radar are on the trip's scan sheet, which the driving map's Scan button opens.

This document is the contract every part follows: the backend that reports congestion, the
SwiftUI app, the React Native app and the Blender assets. Sections 1 to 7 are rules; section 8
lists what is and is not connected.

The radar reports traffic congestion that a traffic service reported for the route. It does
not detect vehicles or obstacles and is not a collision-avoidance system. No wording may imply
otherwise.

## 1. Who decides what

| Part | Decides | Never does |
| --- | --- | --- |
| Backend (TomTom) | Which stretches are congested, their severity, delay, road name, direction, and when that was read; which lighter stretches are minor stretches, and the level of the delay no stretch carries (`unmarkedLevel`) | Vehicle position, drawing |
| Device | Where the vehicle is along the route (GPS snapped to the route), what is in range, what to show | Classifying traffic; a client never computes a severity |
| Blender | The traffic light housing, lens shading, lens glow, navigation arrow, congestion diamond | Any text, distance, route or state |

Severity thresholds live in the backend only (`backend/prediction/congestion.ts`). Both clients
implement the same presentation rules (section 4) and run the same scenario table (section 7)
in their own test suites, so they cannot drift apart silently.

## 2. Wire contract: `POST /route`

The existing answer gains two members: `congestion`, below, and `guidance`, the turn-by-turn
directions (section 2.1). Everything else is unchanged.

```
congestion: null | {
  checkedAt: string,            // ISO-8601, when the traffic service was read
  source: 'tomtom' | 'fixture', // 'fixture' is made-up test data, never live
  lengthMeters: number,         // length of `points` as the server measured it, > 0
  zones: [{
    id: string,                 // stable for the same jam between two answers when the service gives an id
    startMeters: number,        // offset along `points` from its first point
    endMeters: number,          // startMeters < endMeters <= lengthMeters
    severity: 'moderate' | 'heavy',
    delaySeconds: number | null,// extra travel time in the zone; null when not reported
    roadName: string | null,    // display name, e.g. "US-50 East" or "J Street"; null when unknown
    direction: 'north' | 'east' | 'south' | 'west' | null,
    kind: 'jam' | 'road_work' | 'closure' | 'other'
  }],
  roads: [{                     // names of the roads the route follows, for "where am I"
    startMeters: number,
    endMeters: number,
    name: string                // same display rule as roadName
  }],
  minorStretches: [{            // since 2026-12-04; missing on older servers
    id: string,                 // unique across zones and minor stretches together
    startMeters: number,
    endMeters: number,
    delaySeconds: number | null,// null when the service graded it minor without a delay
    roadName: string | null,
    direction: 'north' | 'east' | 'south' | 'west' | null,
    kind: 'jam' | 'road_work' | 'other'   // never 'closure': a closure is always a heavy zone
  }],                           // no `severity` member
  unmarkedDelaySeconds: number | null,    // whole seconds, >= 0
  unmarkedLevel: 'light' | 'moderate' | 'heavy' | null
}
```

Rules:

- `congestion: null` means **unknown**: the route came from the fallback router, the server has
  no traffic source, or the traffic service did not answer the question. A missing member
  means the same (an older server).
- `zones: []` with a non-null `congestion` means the traffic service was asked and reported
  nothing on the route that grades moderate or heavy: **confirmed clear** at `checkedAt`.
  Light traffic is known traffic and is not a zone.
- Unknown is never shown as clear. This distinction is carried end to end.
- Zone and road offsets are measured along the `points` actually sent (the thinned path), so a
  zone lands where the client draws it. `lengthMeters` is the length of those points on the
  same measure. A client turns an offset into a fraction (`offset / lengthMeters`) and applies
  that fraction to its own measure of the polyline and to `distanceMiles` (the driving
  distance the routing service reported), so distances shown to the driver are driving
  distances along the route, never straight lines.
- Zones are sorted by `startMeters` and do not overlap. The backend merges touching zones of
  the same severity and lets the heavier zone win where two overlap.
- Severity (backend only): `heavy` when the service grades the delay major or the road is
  closed, or the zone's delay is at least 10 minutes; `moderate` when it grades it moderate or
  the delay is at least 4 minutes; anything lighter is not a zone. The delay thresholds apply
  to the joined stretch: lighter sections that touch (or lie within 150 m of each other) are
  joined and their delays added before grading, and a merged zone is graded again on its
  summed delay, so several small slowdowns that add up to a real one are not sent as clear.
  Lighter sections join only each other; a lighter section beside a zone already graded
  moderate does not add its delay to it. Two reports of one event (same id, same positions)
  count once.
- The backend fails closed. `congestion` is `null`, not a list with something left out, when
  - a traffic section comes without both of its positions, whatever its grade;
  - a section graded moderate or heavy cannot be placed on the path: its positions are not
    whole numbers, are reversed, lie wholly off the path, or leave it shorter than 1 m;
  - thinning the path leaves a zone shorter than 1 m.

  A section that is only partly off the path is pulled back onto it and kept. A lighter
  section that cannot be placed is left out and the answer stays.
- `roadName` gets the direction of travel appended for numbered roads ("US-50 East", "I-80
  East") and not for streets ("J Street"). A zone's `direction`, and the direction word in
  its name, come from the ground the zone covers on the road it is named after; with under
  30 m on that road the name is the bare number and `direction` is `null`; with no named
  road it is the zone's first point to its last. When the service's own label for the road
  already ends in a direction ("I-80 W"), that word is the one in the name.
- `POST /fixture/congestion` zones go through the same rules, so a zone posted as moderate
  with a delay of 10 minutes or more is sent as heavy.
- `minorStretches`, `unmarkedDelaySeconds` and `unmarkedLevel` (since 2026-12-04) say where the
  rest of a slower trip's delay lies. Only the Map's overview line and its legend use them
  (section 4.8). A minor stretch is a stretch the backend found slower than free flow but
  lighter than a zone; it has no severity, is never a zone, lights no lamp, is never drawn on
  the driving map and is never spoken. Minor stretches are sorted by `startMeters`, overlap
  neither each other nor any zone, are measured along `points` like zones, and the list is
  present whenever `congestion` is not null (empty when nothing qualifies). Which sections
  qualify is the backend's decision (`backend/prediction/congestion.ts`).
- `unmarkedDelaySeconds` is the trip's delay (`traffic`'s live less free-flow time, in whole
  seconds) less the delays on the zones and minor stretches, never below zero.
  `unmarkedLevel` is the level the backend's trip thresholds give that delay alone, as if it
  were the whole trip's, so it is never worse than `traffic.level`. Both are `null` when
  `traffic` is `null` or was read at another moment than this `congestion` (its `checkedAt`
  differs). Clients never grade a level or a severity themselves.
- The three are additions only: `zones` and `roads` are the same with or without them, an
  older client ignores them, and a newer client talking to an older server behaves exactly
  as before.
- No `/route` request carries the vehicle's moving position. The route is always asked for
  the trip's start and destination, so the server's cached TomTom answer serves every ask
  inside its cache time (5 minutes for live traffic). Both apps let a trip start from
  "current location". In the Swift app (since 2026-12-04, the default in Live mode) the start
  is the position read when the Map was shown, and a trip pins it once more from its first
  accurate fix (100 m or better) when that is 100 m or more away, then never moves it during
  the trip (`WaitItOutModel+StartLocation`). In the React Native app the radar asks with one
  start point, the first position the phone reported for that trip's
  advice, pinned for the trip and never updated as the vehicle moves. That app's advice
  request (`/verdict`) is paused while the radar is open, so nothing reports the moving
  position during a drive.

How a client reads the answer (both platforms):

- `congestion` null or missing, `fallback` true or missing, an unreadable `checkedAt`, an
  unknown `source`, a `lengthMeters` that is not a positive number, `zones` that is not a
  list, or **any zone in it that cannot be read** (not an object, a severity other than
  `moderate` or `heavy`, offsets that are not numbers, a reversed or empty stretch, or one
  wholly outside the route): traffic is not reported. A zone is never dropped on its own,
  because the stretch it covered would then draw as clear.
- Offsets are clamped into the route; a zone that runs past the end is kept up to the end.
- The minor-stretch extension is read as one unit, after the zones and never changing them.
  It is absent (all three members) when `minorStretches` is missing or not a list, when any
  minor stretch cannot be read (not an object, offsets that are not numbers, a reversed or
  empty stretch once clamped, or one wholly outside the route), when `unmarkedLevel` is not
  exactly `light`, `moderate` or `heavy`, or when `unmarkedDelaySeconds` is not a number of at
  least zero. A `null` (or missing) `unmarkedLevel` or `unmarkedDelaySeconds` is only no value
  for that member. A missing list and an empty list stay different: missing is an older
  server, empty is "nothing minor found". A minor stretch's other members are read as a
  zone's are; any `severity` it carries is ignored, and one without an `id` is named
  `minor-<start metres rounded>-<end metres rounded>`.
- `delaySeconds` of zero or less is no delay; a blank `roadName` is no name; an unknown
  `direction` is no direction; an unknown `kind` is `other`; a missing `roads` list is empty;
  a zone without an `id` is named `zone-<start metres rounded>-<end metres rounded>`.
- Fewer than two points that are places (finite coordinates on the globe: latitude within
  90, longitude within 180): the route could not be loaded (`failed`). A `distanceMiles` of
  zero: no driving route (`noRoute`).

### 2.1 Turn-by-turn directions: `guidance`

The answer's second new member. It feeds the driving map's turn banner (section 4.8).

```
guidance: null | {
  source: 'tomtom' | 'osrm' | 'fixture', // who wrote the directions; 'fixture' is made-up test data
  lengthMeters: number,                  // length of `points` as the server measured it, > 0
  steps: [{                              // sorted by atMeters; steps at one place keep their order
    atMeters: number,                    // where the maneuver happens, 0..lengthMeters along `points`
    maneuver: string,                    // one of the 16 spellings below
    road: string | null                  // display name of the road taken from there; null when unknown
  }]
}
```

The 16 maneuver spellings: `depart`, `straight`, `slight_left`, `slight_right`, `turn_left`,
`turn_right`, `sharp_left`, `sharp_right`, `keep_left`, `keep_right`, `u_turn`, `roundabout`,
`merge`, `ramp_left`, `ramp_right`, `arrive`.

Rules (backend, `backend/prediction/guidance.ts` and the routing providers):

- Directions come only from the router that drew the path. TomTom is asked for maneuver codes
  (`instructionsType=coded`) only on the route for right now, the same call that asks for the
  traffic sections; a route asked for a departure time has no directions. OSRM is asked with
  `steps=true`. The fixture makes its own (below). Nothing invents a turn from the shape of
  the line. `null` or a missing member means the router gave none.
- `guidance` is independent of `fallback` and of `congestion`. Directions are not traffic: a
  fallback route keeps the directions of the router that drew it (the fallback sets only its
  `congestion` to `null`), and a route with unknown traffic can still have directions.
- Step offsets are measured along the `points` actually sent, on the same measure as zone
  offsets: the server measures the router's steps along the full path and carries them
  through the same kept points as the congestion (`remeasureGuidance`). A step at a kept point
  lands exactly on it.
- The road: for TomTom the first non-blank road number, else the street; for OSRM the step's
  `ref`, else its `name`. Trimmed; blank is `null`.
- An entrance ramp or exit from TomTom takes its side from the turn angle, else from the side
  traffic keeps to, else the right.
- An OSRM ramp or fork takes its side only from a modifier that names one (left or right,
  slight or sharp too). Straight ahead is `straight`, not `merge`: an off ramp that runs
  straight on joins no traffic. Any other modifier, or none, is not known here.
- The backend fails closed. `guidance` is `null`, never a list with a turn left out, when
  - a TomTom instruction is not an object, has no maneuver code, has a code not known here, or
    has neither a usable `pointIndex` nor a `routeOffsetInMeters`;
  - an OSRM step is not an object, has no maneuver type, a modifier that is not text, a
    distance that is not a finite number of 0 or more, or a type and modifier not known here
    (a turn, ramp, or fork without a direction, for one);
  - the path has fewer than two points or no length, or a step's offset is not a number.

  TomTom's waypoint instructions are not maneuvers and are left out; the rest stand.
- `POST /fixture/guidance { steps: [{ atFraction, maneuver, road }] }` sets the made-up steps
  of every fixture route, at shares of its length from 0 to 1. At most 50 steps; `maneuver`
  must be one of the 16 spellings; `road` is text of up to 80 characters or `null`. They
  replace the steps before and are sorted by `atFraction`; an empty list restores the default,
  a `depart` at the start and an `arrive` at the end. Every fixture route carries guidance
  with `source: 'fixture'`, whatever the live conditions.

How a client reads it (iOS, `BackendRouteProvider.guidance(from:geometry:)`; the React Native
app does not read `guidance`):

- Read whatever `fallback` says, and never an error: unusable guidance never costs the route
  or its congestion.
- No guidance (the driving map then shows no turn) for: a missing, `null` or non-object
  `guidance`; a `source` other than the three above; a `lengthMeters` that is not a finite
  number above zero; geometry that cannot be measured; `steps` missing or not a list; or
  **any step in it that cannot be read**: one that is `null` or not an object, whose
  `atMeters` is not a finite number, or whose `maneuver` is not one of the 16 exact
  spellings. A step is never dropped on its own, because a missing turn must never be silent.
- An empty `steps` list is guidance with no steps.
- `atMeters` is clamped into `0..lengthMeters` and turned into route miles like a zone offset
  (section 3). A blank road, or a road that is not text, is no road.

## 3. Units and the route measure

The engine works in **route miles**: 0 at the route's first point, `distanceMiles` at its last.

- `routeMiles(of offsetMeters) = offsetMeters / lengthMeters * distanceMiles`.
- A polyline position is a fraction of the client's own measured length of `points`; a
  fraction `f` is at route mile `f * distanceMiles`.
- Vehicle progress is a route mile. Remaining distance to a zone is
  `zone.startMiles - progressMiles`.

## 4. Presentation rules (identical on both platforms)

Sections 4.1 to 4.7 hold on both platforms. Section 4.8, the driving map, is iOS only; it is
built from the same reading and adds nothing to the rules before it.

On iOS the radar is open while a trip is under way on the driving map, from Start to End. Where
this contract says "when the radar opens" or "while it is open", that is the trip. Opening or
closing the scan sheet changes nothing.

### 4.1 Traffic knowledge

The radar has a route snapshot: the geometry and the congestion that came in the **same**
answer, plus when the device received it. Geometry and zones are never mixed across answers.

Traffic is **unknown** when any of these holds (first match gives the reason):

| Reason | When | Detail line |
| --- | --- | --- |
| `noRoute` | no driving route | `No driving route to scan` |
| `loading` | the first answer has not arrived (on React Native also while the trip's start point is still being read) | `Checking traffic on your route` |
| `failed` | the route could not be loaded, or the server has no route service | `Traffic could not be loaded` |
| `notReported` | `congestion` is null or missing, the route is a fallback route, or the congestion cannot be read in full (section 2) | `The team backend sent no traffic for this route` |
| `outOfDate` | 10 minutes have passed since the device received the snapshot, or 15 minutes since its `checkedAt` (`checkedAt` counts only when it is not later than the receipt), or the device clock now reads earlier than the receipt | `Traffic data is out of date` |
| `locationDenied` | location access is refused | `Location access is off for this app` |
| `approximateLocation` | only approximate location is allowed, where the platform can tell | `Precise Location is off for this app` |
| `noPosition` | no usable position yet, or none for 20 seconds | `Waiting for your position` |
| `lowAccuracy` | the position's accuracy is worse than 100 m for 20 seconds | `GPS signal is too weak to place you on the route` |
| `offRoute` | three fixes in a row farther than max(75 m, 1.5 x accuracy) from the route, or the vehicle moving back along the route (three accepted fixes in a row each behind the last, or 200 m back in all; any forward fix starts the count again) | `You are off the planned route` |

Otherwise traffic is **known**.

Details of the position rules:

- A fix is first placed within a window around the last progress; when the best place in the
  window is farther than the off-route limit, the whole route is tried before the fix counts
  as away.
- After 20 seconds without a fix the vehicle counts as not placed until a fix places it on
  the route again; a weak or off-route fix does not bring the old position back. A device
  clock that reads earlier than the last fix counts as that silence. A silence starts
  afresh: the speed, the count of fixes away from the route, the weak-accuracy time and the
  backward count are all forgotten.
- `lowAccuracy` and `offRoute` outrank the plain "not yet placed" `noPosition`, so a vehicle
  that has never been placed because it is off the route says so.
- Fix times are compared on the device clock: a fix is stamped with the earlier of its own
  time and the time it arrived.
- Moving back along the route. Only an accepted fix takes part (valid, not older than the
  newest, accuracy of 100 m or better, within the off-route limit). A fix at the progress or
  less than 30 m behind it is held: the progress stays, and it neither counts nor starts the
  count again. A fix 30 m or more behind counts once and moves the progress back to it. A
  fix ahead of the progress, or the first fix that places the vehicle, starts the count
  again. The 200 m are measured from the progress where the backward run began. A vehicle
  driven back stays placed, its route is drawn gray and it reads `offRoute`.
- With only approximate location allowed no position is read at all.
- React Native only: while location access is refused, a trip with no route on hand reads
  `locationDenied`, since no start point can come; it reads `loading` only while the phone is
  still being asked for one.

The 10 and 15 minutes of `outOfDate` go together with the server's cache: an answer can be up
to 5 minutes old when it arrives and the next ask is 5 minutes later, so a healthy session
never shows a reading older than 10 minutes plus the time one request takes, and no reading
older than 15 minutes is ever shown. A device clock more than 15 minutes ahead of the
server's therefore reads every answer as out of date (never as clear).

Details of the route answers:

- The route is asked for when the radar opens, if the last request for this trip (whoever
  made it) is 5 minutes old or there was none, and then every 5 minutes while it is open.
  A device clock that reads earlier than the last request makes the request due.
- After a passing failure (no connection, a timeout, or a server error of 500 and above) the
  next ask comes after 1 minute, after a second one in a row after 2 minutes, and from the
  third on after the usual 5, whether or not an answer is on hand. After any other outcome,
  a failure that cannot clear on its own included, the next ask is 5 minutes later. Opening
  the radar follows the same rule as a tick. Re-asks never stop for the rest of the drive.
- A failed re-ask keeps the answer on hand until it is out of date. An answer that cannot be
  used as a route (`failed` or `noRoute`) while one is on hand is a failed re-ask.
- When a re-ask for the same trip returns the same path (the same points and distance), the
  vehicle's position, the range lock and what was announced carry over.
- When it returns a different path, and the vehicle is placed on the path on hand with
  nothing wrong with its position but its newest fix would be off the new one, the snapshot
  on hand is kept whole until it is out of date, a fix lands on the new path, or the radar
  closes. A vehicle that is not placed, or is weak, silent or moving back, takes the new
  answer at once.

### 4.2 The primary reading

With known traffic, progress `p` (route miles) and range `r` (miles):

1. Drop zones with `endMiles <= p` (passed).
2. **Current** zone: `startMiles <= p < endMiles`. With several, the heavier, then the earlier start.
3. **Upcoming** zone: the smallest `startMiles > p` with `startMiles - p <= r`.
4. Primary = current, else upcoming, else none (clear).

A zone that starts beyond the range is not shown and does not light a lamp.

### 4.3 The traffic light

Three lamps, left to right: **red, yellow, green**. Exactly one is lit when traffic is known;
none when it is unknown.

| Lamp | When |
| --- | --- |
| red | primary zone is `heavy` |
| yellow | primary zone is `moderate` |
| green | traffic known and no primary zone |
| none | traffic unknown |

Lamp colours are the existing lighting colours: red `#EF4444`, yellow `#EAB308`, green
`#22C55E`. Unlit lamps stay visible in their own dimmed colour.

### 4.4 The words

Four lines, top to bottom.

| | Heading | Title | Distance line | Detail |
| --- | --- | --- | --- | --- |
| Upcoming | `UPCOMING CONGESTION AT` | zone road name, or `Current route` | `<distance> ahead` | `Moderate congestion` or `Heavy congestion`, then ` · +<n> min delay` when a delay is known |
| Current | `CURRENT CONGESTION AT` | zone road name, or `Current route` | `Ends in <distance>` | same as upcoming |
| Clear | `TRAFFIC CLEAR` | name of the road at `p` from `roads`, or `Current route` | `Next <distance>` over min(range, miles left on the route) | `Normal traffic flow` |
| Unknown | `TRAFFIC DATA UNAVAILABLE` | `Current route` | `Unable to verify upcoming conditions` | the reason's detail line (4.1) |

A delay of zero or less is treated as no delay. A blank road name is treated as no name.
When two zones start at the same mile, the heavier one is the upcoming zone.

`<distance>`:

- under 0.1 mile: feet, rounded to the nearest 50, at least 50: `250 feet`
- otherwise miles rounded to one decimal: `8.4 miles`, `0.4 miles`, `18.2 miles`
- a rounded value with a zero decimal drops it: `2 miles`, `5 miles`, and `1 mile` in the singular
- the same number format serves the marker labels (`8.4 mi`, `2 mi`); a marker under 0.1 mile
  reads in feet (`250 ft`)
- arc labels use the same format but keep up to two decimals, because the 1 mile range has arcs
  at `0.25 mi` and `0.75 mi` and a label must name the distance its arc is at

`<n>` is the delay in whole minutes, rounded, at least 1.

A source note is always shown under the radar and is part of the spoken description:

- live: `TomTom, checked <time>`
- fixture: `Test fixture, not live traffic, checked <time>`
- simulation: `Simulated drive, not live traffic`
- nothing on hand (no answer yet, or none that could be read): `No traffic data received`

A reading that is not live traffic says so where it cannot scroll away: the simulation and
fixture sentences above are also pinned under the header, outside every scrolling area, at
every text size and in every build. The traffic light has a worded label for assistive
technology (`Traffic light: red.`, `Traffic light: yellow.`, `Traffic light: green.`,
`Traffic light: no lamp lit.`).

### 4.5 The radar scene

- The vehicle arrow is fixed near the bottom centre and points up. Everything else moves.
- The visible route is the part from `p` to `p + range` (or the route's end).
- A point `d` miles ahead along the route is drawn at radius `d / range` of the radar's reach.
  Distance arcs are at fixed radii, so a marker 8.4 miles ahead always sits between the 5 and
  10 mile arcs. This is along-route distance, not straight-line distance.
- Its angle is the bearing from the vehicle to that point, relative to the route's heading at
  the vehicle, multiplied by 0.65 and clamped to plus or minus 45 degrees. Left of the heading
  draws left. The heading is the bearing from the vehicle to the route point
  `max(0.03 miles, 2% of range)` ahead.
- Route colours: green where no zone covers it, yellow in a moderate zone, red in a heavy
  zone. With unknown traffic the whole route is gray.
- A diamond marker sits at the start of every zone that starts ahead within range, with its
  distance label (`8.4 mi`). A current zone has no marker; the route under the vehicle carries
  its colour. A marker's colour is repeated in words: the primary zone in the reading, and
  every zone ahead, with its severity, in the scope's spoken label (`Moderate congestion 5.4
  miles ahead and heavy congestion 15.2 miles ahead`).
- In a live session no route is drawn until the vehicle has been placed on it.
- When there was no picture before, the route or the kind of session changes, or the progress
  jumps by more than 0.25 mile (the radar opened mid-route, a new path, the vehicle placed
  again after a silence, the simulation's half-mile step), the scope shows the new picture at
  once, range included; it does not animate through the miles in between. Driving never
  jumps: the simulated drive moves 0.05 mile per update at its default speed and pace.
- Arcs by range:

| Range | Arcs (miles) |
| --- | --- |
| 1 | 0.25, 0.5, 0.75, 1 |
| 3 | 1, 2, 3 |
| 5 | 1, 2, 3, 4, 5 |
| 10 | 2, 4, 6, 8, 10 |
| 15 | 3, 6, 9, 12, 15 |
| 25 | 5, 10, 15, 20, 25 |

- The label under the radar is `<range> MI TRAFFIC SCAN`.

### 4.6 Range

Presets: 1, 3, 5, 10, 15, 25 miles. The preference is **Automatic** (default) or one preset.
The driver can change it only while stopped (speed under 3 mph, or no speed yet); while moving
the control is disabled and says so. When the speed is lost after the vehicle was moving at
3 mph or more, the control stays disabled until a fix under 3 mph arrives or the session ends.

Automatic picks, in order:

1. From speed: unknown or under 5 mph gives 5; under 25 mph gives 3; under 45 gives 5; under
   60 gives 10; otherwise 15. A band is left only when the speed is 5 mph past its edge.
   The band is remembered between picks on its own, apart from the range, because two bands
   give 5 miles and rules 2 and 3 can change the range without the speed changing. The memory
   lasts for the whole session; a new route or a new preference does not clear it, and under
   a preset the band keeps following the speed, so Automatic continues from the vehicle's
   own band.
2. If the nearest zone ahead is beyond that but within 25 miles: the smallest preset that
   reaches it.
3. Never more than the smallest preset that covers the miles left on the route.

A change of range is animated; with Reduce Motion it is applied at once.

### 4.7 Voice alerts (optional, off by default)

- One alert when a zone first becomes the upcoming primary zone:
  `Upcoming congestion on US-50 East, 8 miles ahead. Estimated delay of 6 minutes.`
- One alert when the vehicle enters a zone:
  `Entering moderate congestion on US-50 East. Estimated delay of 6 minutes.`
- Without a road name: `on your route`. Without a delay: the second sentence is left out.
- Spoken distance: at 1.5 miles or more, whole miles (`8 miles`); from 0.95 up to 1.5, `1 mile`;
  below that, the display format (`0.4 miles`, `250 feet`).
- Never the same zone and phase twice, and never two alerts less than 30 seconds apart; an
  alert that falls inside that gap is dropped, not queued.
- Nothing is spoken for clear or unknown traffic.
- "The same zone" means the same `id`, or a stretch that overlaps one already announced in
  the same phase (the same jam can come back with a new id in a later answer). A new path
  for the same trip does not clear what was announced or the 30 second gap; a new trip does.
- In the simulated drive every alert starts with `Simulated drive, not live traffic. `.
  Recalculate keeps what was announced and the gap; Reset is a new drive and clears them.
- The overlap is compared in route miles, also across two different paths of one trip.
- Alerts are spoken on iOS only. On React Native the same rules run in the engine and its
  tests, and no screen speaks.

### 4.8 The driving map (iOS only)

The Map tab's trip mode. Everything on it comes from one pure value, `DrivingPresentation`
(`Radar/DrivingPresentation.swift`), which `Radar/WaitItOutModel+Radar.swift` builds together
with the radar's presentation on every radar update and stores in
`WaitItOutModel.drivingPresentation`. The lamp, the highlights and the words therefore come
from the same reading, and the directions and the drive time from the same route answer as
the route drawn. The map places it and decides nothing.

**Starting and ending.**

- The Map's Directions card shows Start Directions (`map.startTrip`) while the radar
  can run (`radarAvailability.canOpen`): always in the Demo data mode, and in Live mode when
  the host supplied both a route provider and a location source.
- Start opens the radar's session (`openRadar()`) and calls `startRadarSimulation()`. In the
  Demo data mode that starts the simulated drive moving, in every build; in Live mode it does
  nothing. The same map becomes the driving map; there is no other screen.
- End (`driving.endTrip`, spoken "End trip") closes the session, and the Map frames home and
  campus again. A trip that ends under the map, for example because the data source changed,
  does the same.
- The radar's one clock is `RadarClock` (`Screens/Map/Driving/RadarClock.swift`), a task that
  the app's root view (`WaitItOutRootView`) runs above the tabs while a trip is under way and
  the app is active. It calls `radarTick(at:)` ten times a second for the simulated drive and
  once a second for a real one. It starts again when the kind of session or the app's
  activity changes, keeps running while the Calendar or Settings tab is shown during a trip,
  and ends when the trip ends or the app is no longer active. The root view also tells the
  model when the app's activity changes.

**The route and its highlights** (`DrivingHighlights.make`).

- The route drawn is the radar's own: the geometry that came with its traffic and its
  directions. Behind the vehicle it is gray. Ahead of it, each stretch is drawn once, either
  as a highlight or in the route's usual accent colour, so no line covers another.
- Only known traffic is highlighted. With unknown traffic no highlight is drawn: the whole
  route ahead keeps its usual colour, and nothing reads as clear.
- Only ahead of the vehicle. A zone the vehicle is in is coloured from the vehicle on; a
  passed zone is gone.
- The scan distance is the radar's range (section 4.6, 1 to 25 miles). A zone is shown when
  the vehicle is in it or it starts within the scan distance, the same rule that lights a lamp
  (section 4.2). A shown zone is coloured over its whole length, even where it runs past the
  end of the scan: yellow for moderate, red for heavy, the heavier drawn on top.
- The rest of the scan, from the vehicle to the scan distance or the end of the route, is
  confirmed clear and green.
- Beyond the scan the route keeps its usual colour. A zone that starts out there is not shown,
  so the road there is never called clear.
- Stretches shorter than 0.001 mile are left out. A highlight is drawn on the route's own
  points, so it follows the road's curves.
- Example, the scenario of section 7 at progress 0: at range 25, clear 0 to 8.4, moderate 8.4
  to 10.6, clear 10.6 to 18.2, heavy 18.2 to 21.0 and clear 21.0 to 25.0, with the yellow lamp
  lit. At range 5, clear 0 to 5 only, with the green lamp lit.
- A recalculated route replaces the highlights: they are built again on the new route with its
  own zones, and nothing of the old route's is left.
- Until the vehicle is placed on the route there is no radar route: the Map's own route stays
  in its usual colour, with no highlight and no vehicle, since nothing may suggest where the
  vehicle is.

Before a trip (SwiftUI app, 2026-12-04) the Map's overview colours the whole route
(`RouteLineColoring`). The line never looks better than the traffic row: its worst colour is
never better than the trip's level from `traffic` (green light, yellow moderate, red heavy).
While the row is neutral the line keeps its usual colour. Only current congestion of the
route on screen is used, and a "now" earlier than the receipt (the Map's last minute tick)
counts as the receipt. One plan (`RouteLinePlan`) feeds the line, the legend under the
traffic row and the map's spoken description, so the three always agree.

- **No current congestion.** The whole line is the trip's colour, and the legend says where
  along the route is not known right now.
- **A light trip, or congestion without a usable minor-stretch extension.** The base colour is
  the trip's level and zones only make stretches worse, by DrivingHighlights' rule at progress
  0 with the scan set to the route's length: a heavy zone is red on a yellow line, a moderate
  zone yellow on a green one. Minor stretches are never drawn on a light trip. The extension
  is usable only when `minorStretches` came, `unmarkedLevel` is not `null` and is no worse
  than the trip's level, and `congestion.checkedAt` equals `traffic.checkedAt`; otherwise the
  line is exactly what it was before the extension existed.
- **A moderate or heavy trip with the extension.** The zones (in their own colour) and the
  minor stretches (yellow) are marks; the rest of the line takes `unmarkedLevel`'s colour,
  so a trip whose delay sits on a few stretches is green between them. With nothing marked,
  the whole line is the trip's colour; when every zone and minor stretch is too short to draw
  (`DrivingHighlights.minimumMiles`), the zones rule above is used, so the legend still names
  the zones. On a heavy trip whose rest is yellow, the legend names the red marks first and
  then the yellow ones, so the minutes it gives for the rest are only `unmarkedDelaySeconds`. A mark is drawn in its own colour or
  the base's, whichever is worse. When neither the base nor any mark reaches the trip's colour
  (a heavy trip made of moderate and minor stretches), every mark below it is raised to it,
  and the legend says that none is heavy on its own. The base is cut around the marks with
  `DrivingHighlights.clearGaps`, whose gaps here mean the base colour, not "confirmed clear",
  and heavier colours are drawn last.

The backend reports a zone only when a stretch alone is at least moderate
(`congestionSeverity`; lighter neighbouring sections are joined and kept only if together they
reach it), so a delay made of many small slowdowns has no zone; the minor stretches and the
unmarked level are what let the overview show where such a delay lies. The device never
grades either. The driving map keeps the rule above: only the scan ahead is coloured, from
zones alone, and a minor stretch inside the scan is still drawn green there.

**The vehicle.** The app's `Vehicle` art on a white disc, at the place on the route the
tracker gave it (section 4.1). The device's live location is never drawn; a trip that starts
at the current location shows that start as an ordinary pin labeled "Start", where the trip
began.

**The traffic light** (`driving.light`, `DrivingLight.make`). A small vertical light at the
right edge under the banner: red on top, yellow in the middle, green at the bottom. The lamp is
the one section 4.3 lights; the lamps change as in section 5. Beside it, on a small dark card,
two lines:

| Reading | Title | Status |
| --- | --- | --- |
| Upcoming | zone road name, or `Current route` | `Moderate · 8.4 mi ahead` or `Heavy · 8.4 mi ahead` |
| Current | zone road name, or `Current route` | `Moderate · 1.2 mi remaining` (miles to the zone's end) |
| Clear | the road the vehicle is on, or `Current route` | `Clear · next 5 mi` over min(range, miles left on the route) |
| Unknown | the road the vehicle is on, or `Current route` | `Traffic unavailable`, every lamp dim, and under it the reason's detail line (section 4.1) |

The road the vehicle is on comes from the congestion's `roads` first, then from the road of
the last direction step at or before the vehicle, the `arrive` step aside. A step without a
road means the road is not known: the title is `Current route`, and an earlier step's road
is never carried onto it. Unlike the Unknown row of section 4.4, the
title of unknown traffic names that road when one is known. Distances use the marker format
(`8.4 mi`, `250 ft`). The card is one accessibility element: the lamp sentence of section 4.4
(`Traffic light: yellow.`), then the lines.

**The turn banner** (`driving.banner`, `DrivingInstruction.make`).

- With directions: the next step that is not `depart` and not yet passed (a step up to 0.01
  mile behind the vehicle is still shown), its arrow, how far along the route it is (`0.4 mi`,
  `250 ft`), and what to do there.
- Without directions (`guidance` missing or unreadable), or with no step left to show (an
  empty `steps` list, or every step passed): `Follow the route`, the miles left,
  and `On <road> to <destination>` or `To <destination>`. Never a turn.
- Within 0.02 mile of the end of the route: `You have arrived`.
- Before the vehicle is placed: the reason's detail line, such as `Waiting for your position`.
- `<destination>` is the campus's name on a real drive and `your destination` in the
  simulation.

| Maneuver | With a road | Without |
| --- | --- | --- |
| `depart` | `Head out on <road>` | `Head out` |
| `straight` | `Continue onto <road>` | `Continue straight` |
| `slight_left`, `slight_right` | `Bear left onto <road>`, `Bear right onto <road>` | `Bear left`, `Bear right` |
| `turn_left`, `turn_right` | `Turn left onto <road>`, `Turn right onto <road>` | `Turn left`, `Turn right` |
| `sharp_left`, `sharp_right` | `Make a sharp left onto <road>`, `Make a sharp right onto <road>` | `Make a sharp left`, `Make a sharp right` |
| `keep_left`, `keep_right` | `Keep left onto <road>`, `Keep right onto <road>` | `Keep left`, `Keep right` |
| `u_turn` | `Make a U-turn onto <road>` | `Make a U-turn` |
| `roundabout` | `At the roundabout, exit onto <road>` | `Go through the roundabout` |
| `merge` | `Merge onto <road>` | `Merge` |
| `ramp_left`, `ramp_right` | `Take the ramp on the left to <road>`, `Take the ramp on the right to <road>` | `Take the ramp on the left`, `Take the ramp on the right` |
| `arrive` | `Arrive at <destination>` | `Arrive at <destination>` |

**The bottom bar** (`driving.bar`, `DrivingArrival.make`).

- `Arrive <time>` when there are minutes to scale, then `<minutes> · <miles> left` (`18 min`,
  `1 h 5 min`). Without minutes: `Arrival time not available` and the miles left alone; with
  no route yet, `Arrival not known yet`.
- A real drive scales the backend's drive time with traffic (`traffic.liveMinutes` from the
  same answer) by the share of the route still ahead, and only while that reading is current:
  less than 10 minutes since the device received it (`TrafficReading.lifetime`), and a device
  clock not earlier than the receipt. Otherwise only the miles are shown.
- The simulated drive uses its set speed plus the delays of the zones still ahead: the whole
  delay of a zone ahead, and the share still ahead of the zone the vehicle is in. At a speed
  of 0, or while its traffic is unknown (the delays ahead are then not known), only the
  miles.
- Within 0.02 mile of the end of the route, where the banner says `You have arrived`, only
  the miles, on either drive.
- A small label for traffic that is not live (`driving.dataLabel`): `Simulated traffic` for the
  simulated drive, `Test traffic data` for the backend's fixture. Live traffic has none.
- Scan (`driving.scan`, spoken "Traffic scan details") opens the scan sheet; End ends the trip.

**The camera** (`DrivingCamera`). Heading-up along the route's direction, read 0.05 mile ahead
of the vehicle, at a fixed driving zoom: 1,600 m from its centre, tilted 40 degrees. The centre
is 110 m ahead of the vehicle and 70 m to the right of the route, so the road ahead runs a
little left of the middle, clear of the light. The zoom never changes for traffic: a slowdown
beyond the visible map is told by the light's words. On a real drive the camera glides
linearly over each one-second update; the simulated drive, updated ten times a second, moves
it at once without animation, and so does Reduce Motion. Moving the map stops the camera from
following until Re-center (`driving.recenter`). The compass is hidden while driving.

**Other parts.**

- In the simulated drive a `Simulated destination` marker sits at the end of the route and the
  home and campus pins are not drawn; on a real drive the pins stay (a current-location start
  reads "Start", and a start not yet known is not drawn).
- The scan sheet (`radar.screen`, `TrafficRadarScreen`) is the radar of sections 4.3 to 4.7:
  the horizontal light, the four lines, the scope with its source note, the range and voice
  options, and in development builds the simulation panel. It neither opens nor closes the
  radar and has no clock: the trip and its clock run on under it, Close (`Close traffic scan`)
  returns to the same drive, and the sheet closes itself when the trip ends under it.
- The banner, the light's card and the bottom bar grow with Dynamic Type up to
  `.accessibility1` (`DrivingLayout.largestTextSize`) and no further: past it, on an iPhone
  held upright, they would cover the road and the vehicle. VoiceOver reads every word at any
  size.
- On an iPhone in landscape the Map's side column is not shown while driving: the banner stays
  on top and the bar at the bottom.

## 5. Motion and safety

- Lamp changes fade over 0.35 s; marker and route movement between updates is interpolated
  linearly; range changes ease over 0.6 s. Nothing flashes, sweeps or loops.
- Reduce Motion: every change is applied at once.
- No interaction is required while driving. Every colour has words next to it.
- Stale and unavailable data are stated in words, never implied by an old picture.
- The display is kept awake while the radar is open and the app is active (the simulated
  drive included), where the platform adapter exists, so a drive never needs a touch to keep
  the radar on screen. It is released when the radar closes, the data source changes or the
  app is no longer active. iOS has the adapter; React Native does not (section 8). On iOS
  "open" means a trip is under way on the driving map (section 4.8).
- iOS asks for location access when the radar opens (Start Directions on the Map) if it was
  not asked already, which in Live mode it usually was, when the Map first needed the trip's
  current-location start; and again when access given once has run out: whenever the status
  goes back to "not determined" during a session, and when the app becomes active with the
  radar open and the status not determined.
- At accessibility text sizes the scan sheet's title may shrink to half size to stay on one
  line beside Close; it is never drawn under it.
- The driving map's compact light follows the same rules as the horizontal one: a lamp change
  fades over 0.35 s, Reduce Motion applies it at once, and nothing flashes or loops.

## 6. Assets (Blender)

Generated by `scripts/blender/build_radar_assets.py`; never edited by hand. The editable scene
is `design/radar/WaitItOutRadar.blend`.

| Asset | Canvas (pt) | Kind | Use |
| --- | --- | --- | --- |
| `RadarLightHousing` | 240 x 72 | full colour | the housing with three empty lens wells |
| `RadarLens` | 44 x 44 | template (alpha) | lens face, tinted per lamp, dimmed when unlit |
| `RadarLensGloss` | 44 x 44 | full colour | fixed glass highlight over each lens |
| `RadarLensGlow` | 72 x 72 | template (alpha) | soft glow of the lit lamp, tinted, fades in and out |
| `RadarArrow` | 36 x 36 | full colour | vehicle arrow, points up |
| `RadarDiamond` | 20 x 20 | template (alpha) | congestion marker, tinted by severity |
| `RadarLightHousingCompact` | 40 x 112 | full colour | the driving map's vertical housing with three empty lens wells (section 4.8) |

Lens centres in the housing: x = 48, 120, 192; y = 36 (points, top-left origin). The glow canvas
is 72 points and lens centres are 72 points apart, so a lit lamp's glow ends before the next
lens begins. No text, distance, route or state is baked into any asset. The lamp colour is a
tint applied in code, so there is one lens image, not one per state.

The compact light uses the same lens, gloss and glow images. Its lens centres, top down (red,
yellow, green): x = 20; y = 22, 56, 90 (points, top-left origin). The lens and gloss are drawn
at 28 points, and its wells are the horizontal housing's wells scaled by 28 / 44. The centres
are 34 points apart and the glow is drawn at 44 points (`compactGlowSize`): the glow image is
brightest at about 0.59 of its half-width and gone by about 0.89, so it shows as a halo just
outside the lens and has faded by about 19.6 points from the centre, before the next lens's rim
at 20 points. These numbers live in `Design/RadarLightLayout.swift` (`compactHousingWidth`,
`compactHousingHeight`, `compactLensSize`, `compactLensSpacing`, `compactFirstLensCenterY`,
`compactLensCenterX`); the build script reads them by name and stops when a well would not fit
inside the rim.

## 7. Scenario table (run by both test suites)

Route: 26 miles. Zones: `US-50 East`, moderate, miles 8.4 to 10.6, delay 6 minutes; `I-80
East`, heavy, miles 18.2 to 21.0, delay 18 minutes. Range 25 unless stated.

| Progress | Range | Lamp | Heading | Title | Distance line | Detail |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | 25 | yellow | UPCOMING CONGESTION AT | US-50 East | 8.4 miles ahead | Moderate congestion · +6 min delay |
| 3 | 25 | yellow | UPCOMING CONGESTION AT | US-50 East | 5.4 miles ahead | Moderate congestion · +6 min delay |
| 3 | 5 | green | TRAFFIC CLEAR | Current route | Next 5 miles | Normal traffic flow |
| 8.4 | 25 | yellow | CURRENT CONGESTION AT | US-50 East | Ends in 2.2 miles | Moderate congestion · +6 min delay |
| 10.6 | 25 | red | UPCOMING CONGESTION AT | I-80 East | 7.6 miles ahead | Heavy congestion · +18 min delay |
| 19 | 25 | red | CURRENT CONGESTION AT | I-80 East | Ends in 2 miles | Heavy congestion · +18 min delay |
| 21 | 25 | green | TRAFFIC CLEAR | Current route | Next 5 miles | Normal traffic flow |
| 25.97 | 25 | green | TRAFFIC CLEAR | Current route | Next 150 feet | Normal traffic flow |
| any, traffic unknown | 25 | none | TRAFFIC DATA UNAVAILABLE | Current route | Unable to verify upcoming conditions | reason line |

At progress 3, range 25, the markers are 5.4 and 15.2 miles ahead. At progress 0 they are 8.4
and 18.2.

Minor stretches never change this table: a route with only minor stretches reads the clear
rows, and minor stretches light no lamp (`RadarReadingTests`, `DrivingMapTests`).

### 7.1 Simulated drive (development only)

The simulation feeds the same engine as a real drive: it only supplies a route, zones and a
progress. Everything it shows is labeled `Simulated drive, not live traffic`; on the iOS driving
map the label is `Simulated traffic` (section 4.8). It is offered only in the Demo data mode on
iOS and only in development builds on React Native, never in the live driving interface.

Both platforms build the same two routes from the same formula, for `i` in 0 through 60 and
`t = i / 60`:

| Route | Latitude | Longitude | `distanceMiles` |
| --- | --- | --- | --- |
| Main | `38.5550 + 0.1400 t + 0.0200 sin(2 pi t)` | `-121.4500 + 0.3600 t + 0.0300 sin(4 pi t)` | 26 |
| Recalculated | `38.5550 + 0.1400 t - 0.0250 sin(pi t)` | `-121.4500 + 0.3600 t + 0.0200 sin(3 pi t)` | 24 |

- Main route zones: the two of section 7.
- Recalculated route zones: `Business 80 East`, heavy, miles 4.0 to 5.5, delay 9 minutes.
- Speed 60 mph by default (0 to 75). Time runs at 1, 10 or 30 times real time (30 by default),
  so the whole drive takes under a minute.
- Controls: start, pause, reset, step forward 0.5 miles, scrub progress, range (Automatic or a
  preset), cycle a zone's severity (moderate, heavy, cleared), all congestion on or off, traffic
  data available or unavailable, recalculate the route (switches to the other route with
  progress 0, as a recalculated route starts at the vehicle).
- At the end of the route the simulation stops.
- The routes are lines through the 61 points of the formula, not snapped to real roads; a real
  drive uses the backend's geometry.
- iOS only: Start on the Map starts the drive moving, in every build. In a development build
  the controls are on the scan sheet.
- iOS only: each route carries made-up directions for the driving map's turn banner, placed
  where its line bends and labeled simulated with everything else:

| Route | Steps (route miles, maneuver, road) |
| --- | --- |
| Main | 0 `depart` Capitol Mall; 6.2 `slight_left` Stockton Boulevard; 7.5 `turn_right` US-50 East; 17.9 `turn_left` I-80 East; 26 `arrive` |
| Recalculated | 0 `depart` Business 80 East; 7.5 `keep_left` Capital City Freeway; 24 `arrive` |

## 8. Integration status

What is connected, what ran on 2026-12-04, and what did not.

**Connected**

- SwiftUI app: the radar engine in `Packages/WaitItOutUX/Sources/WaitItOutUX/Radar/`, the driving map on the Map tab (Start Directions, section 4.8) with the turn banner, the highlighted route, the compact light and the arrival bar, the scan sheet with the scope opened from it, live mode from the route provider and location source the host supplies, the simulated drive in the Demo data mode (its controls in development builds), voice alerts, the display kept awake while a trip is under way, and the route ask (`POST /route`) with the `congestion` and `guidance` fields. The Map's overview line and its legend read the minor-stretch extension (`minorStretches`, `unmarkedLevel`, `unmarkedDelaySeconds`) through `RouteLinePlan` and `RouteLineColoring` (section 4.8); the radar and the driving map do not.
- React Native app: the radar page from Home, the route ask in `src/api/route.ts` and `src/hooks/useRadarRoute.ts`, the simulated drive in development builds, and the advice request paused while the radar is open (`useVerdict` `paused`). These files are on the `rn-lighting` branch; `src/` on `swift-backend-integration` has no radar files at all. Neither has a driving map, a turn banner or anything that reads `guidance` (a search of both for `guidance`, `maneuver` and the driving map's names finds nothing).
- Team backend: `POST /route` returns `congestion` from TomTom (`backend/prediction/congestion.ts`, `providers/routing/tomtom.ts`), with `minorStretches`, `unmarkedDelaySeconds` and `unmarkedLevel` since 2026-12-04, with a 6-hour route cache and a 5-minute live traffic cache, and `guidance` (`backend/prediction/guidance.ts`) from TomTom's coded instructions on the route for right now and from OSRM's steps; the fixture server sets it with `POST /fixture/guidance`.
- Blender: `scripts/blender/build_radar_assets.py` writes the assets in `design/radar/`, `RadarLightHousingCompact` included; no text is baked in.

**Ran on 2026-12-04**

- iOS unit tests (`WaitItOutUXTests`, iPhone 17e simulator): 1323 executed, 1 skipped (the existing keychain test), 0 failures.
- iOS UI tests `TrafficRadarUITests` (3) and `LiveModeUITests` (3): 6 executed, 0 failures.
- `scripts/check_project_structure.py`: 0 errors, 0 warnings.
- The overview line with the minor-stretch extension (`RouteLineColoringTests`, `RadarWireTests`, `RadarReadingTests`, `DrivingMapTests`) was checked on 2026-12-04 on an iPhone 17e simulator: the package tests ran 1449 tests, 1 skipped (the existing keychain test), 0 failures.
- React Native: `npm test` 68 suites and 1441 tests passed; `npm run typecheck`, `npm run lint` and `npx prettier --check` clean on the changed files.
- Backend Node test runner (`backend`): 813 passed, 0 failed.
- The simulator demonstrated the live unknown state, the denied-location state, and the development simulated drive (US-50 at 8.4 miles, the vehicle moving, the I-80 marker at its distance).
- The driving map and `guidance` were checked on 2026-12-04 on an iPhone 17e simulator: the package tests (1388 run, 1 skipped, 0 failures, with `DrivingMapTests`, `WaitItOutModelDrivingTests`, `RouteGuidanceWireTests`, `DrivingTrafficLightPixelTests` and `VehicleTrackerFastDriveTests`), `TrafficRadarUITests` (4 of 4), the backend's Jest (715, and 1062 for the whole root Jest run) and Node test runner (823) suites with the `guidance.test.ts` files, a clean typecheck, and `scripts/check_project_structure.py` (0 errors, 0 warnings). The README's validation table has the row.

**Fixed in the last review round, each with a test that fails without the fix**

- iOS Map: a stray "not found" on a route on screen no longer repeats the route ask on every foreground (`WaitItOutModel+Route.swift`, `testAStrayNotFoundOnARouteOnScreenIsNotRepeatedOnEveryReturn`).
- iOS: an answer with no driving route, while a route is on hand, is a failed re-ask and keeps the route on hand (`testAnAnswerWithNoDrivingRouteIsAFailedReaskWhileARouteIsOnHand`).
- iOS: the retry wait after a failed ask counts from the failure, not from when the ask began.
- React Native: the advice request is not sent while the radar is open, and an answer that is due is asked for when the radar closes (`useVerdict` `paused`; `App.test.tsx`, `traffic radar`).
- React Native: a trip from the current location with location refused reads `locationDenied`, not `loading` forever (`liveRadarTraffic`).
- React Native: a trip's start point from an earlier day is not used by the radar.
- React Native: the "Trip saved" message is dropped when the radar opens, so it does not show again on close.
- React Native: reopening the radar keeps to the spacing of asks and shows the answer on hand (`RadarRouteMemory`, kept by App while the radar is closed).
- React Native: an answer with no driving route, while a route is on hand, is a failed ask.
- React Native: the retry wait after a passing failure counts from the failure.
- React Native: the first fix after a silence is placed near the last place, as the iOS tracker does (`createVehicleTracker`, `places the first fix after a silence near the last place`).

**Not run, or not verified**

- No live TomTom key was used; the traffic values were not checked against TomTom.
- Nobody has checked whether TomTom sends minor (magnitude 1) or delayed lighter TRAFFIC sections on the user's route, or how much of the trip's delay they carry. If it sends none, or they carry under about 269 s of a 2004/1446 s trip, the overview line stays all yellow (the legend's "not tied to any one stretch" cases) and only the legend is more precise. Run `cd backend && npm run check-trip -- --sections` with a key before calling the all-yellow line fixed.
- The team backend was not running in the simulator, so live mode reports the backend as unreachable there.
- No physical device was used. The React Native app was never run on a device, and the React Native radar was not run in a simulator in this round.
- Audible speech (voice alerts) was never heard.
- The iOS UI bundle was not run in full: only `TrafficRadarUITests` and `LiveModeUITests` ran. Seven UI tests outside those classes already fail in this environment, and `FixtureBackendEndToEndUITests` fails on the keychain under `CODE_SIGNING_ALLOWED=NO`.
- The Blender determinism check was not run again in this round.
- The React Native fixes for reopening and for the first fix after silence have no iOS counterpart test; the iOS reopen behavior was not reviewed against the same memory.
- The iOS fix for the retry wait counted from the failure has no unit test that fails without it.
- Known gap: a trip from the current location, when the radar is opened after midnight before the advice has reported a start for the new day, reads "Checking traffic on your route" until the radar is closed, because the advice request does not run while the radar is open. Nothing is shown stale; the radar simply has no start yet.
- The code graph (`graphify-out/`) was not updated after these changes.
- Nothing here records a check of TomTom's coded instructions (`guidance`) against the live service; the backend tests build the TomTom and OSRM bodies by hand.
- The driving map was walked by hand on a simulator in Demo mode and in Live mode against the fixture server, with the location stepped along the route by `simctl location set`: yellow "Moderate · 0.5 mi ahead", then "450 ft ahead", then "0.5 mi remaining" inside the stretch, then red "Heavy · 2.2 mi ahead" past it. `simctl location start` is not usable on the fixture's straight route: its positions drift about 100 m to the side per mile and leave the route after about 0.7 mi. No physical device was used, and both the demo and fixture routes are straight lines, so highlights following a real road's curves were not seen.
