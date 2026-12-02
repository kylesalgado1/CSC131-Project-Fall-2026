# WAIT IT OUT: runnable UX prototype

A runnable iPhone app for the WAIT IT OUT UX. It started as a throwaway mock next to
`../CSC131UX`, which is only a fragment of the real prototype and cannot build. It now has the
real UX: schedule editing, a Day / Week / Month calendar, saved data, and TomTom search,
routing, and travel times. The team can port its screens and the `WaitItOutCore` package into
the full project later.

## Run

```bash
./run.sh
```

That builds the app and opens it on the iPhone 17 simulator; `./run.sh "iPhone Air"` picks
another one. `./run.sh --demo` opens it with stubbed TomTom answers instead (see UI check mode
below), so every screen can be seen without a key. You can also open `WaitItOutDummy.xcodeproj` in Xcode and press Cmd-R. It needs an
iOS 18 or newer simulator. Xcode 27 has no Simulator app, so the script opens DeviceHub.

Activities and settings are saved on the device. To start from scratch, use Settings > Sample
schedule > Clear, or delete the app from the simulator.

## TomTom setup (needed for leave times and destination search)

Without a key the app works, but the details' Leave time card says once that TomTom is not
set up (with Open Settings), the Trip tab says it once above its tiles (which show a dash and
"Needs a TomTom key" instead of values), and destination search is off. Nothing is faked.

1. Create an API key on TomTom's developer portal (developer.tomtom.com, now docs.tomtom.com)
   with the **Routing API**, **Search API**, and **Traffic API** products enabled. A key
   without Traffic still works for everything except the traffic tiles, which then say
   "Traffic is not enabled for this key". City names on the traffic tile come from the Search
   API (Reverse Geocode), so they need no extra product.
2. Add it in the app: **Settings > TomTom > Add API Key**. It is stored in this device's
   Keychain only. Or, for development, put `TOMTOM_API_KEY=your-key` in `.env.local` (git-ignored)
   or export it before `./run.sh`; the script passes it to the app at launch, never into the app
   bundle. A key saved in Settings wins over the launch key.
3. Limits to know: TomTom allows 5 requests per second by default and has monthly free quotas
   (at the time of writing Routing 20,000 and Search 2,500 requests; Traffic Incident Details
   2,500 requests a month, about 83 a day, which is why the traffic around home is asked for
   rarely, see the table below; Reverse Geocode 20,000 requests a month). The app spaces requests at
   least 250 ms apart, backs off for 60 seconds after a 429, waits 600 ms after the last editor
   change before asking, and refreshes an estimate after 10 minutes when the trip leaves within
   2 hours, otherwise after an hour. While an occurrence's details are open, leaving now and the
   times within the next half hour are asked again after 5 minutes. Nothing is asked while the
   app is in the background: iOS suspends it, and the app says so instead of implying it watches
   traffic.
4. Key handling: never in saved files, logs, or error messages (only the last four characters
   are shown). Routing v1 and Search v2 accept the key only as a `key` query parameter, so
   requests go through an ephemeral `URLSession` (no disk cache) and URLs are never logged. For a
   real release TomTom recommends separate keys per app and environment, or a proxy.

## How TomTom is used

| Need | TomTom API | Details |
|---|---|---|
| Destination search | Search API v2 Fuzzy Search, `typeahead=true` | Biased toward the campus. Picking a result stores its name, address, TomTom id, and validated coordinates on the activity. |
| Route and travel time | Routing API v1 Calculate Route | From home to the destination, `arriveAt` = the ideal arrival, car, fastest, `traffic=true`, `computeTravelTimeFor=all`. |
| Leave-home time (Trip tab, editor, reminders) | (calculated) | Ideal arrival minus `travelTimeInSeconds`. Nothing else is subtracted; it is recalculated, never stored, and shown as a suggestion: when to leave is the person's choice. |
| Leave time (the drive home) | Routing API v1 Calculate Route | From the activity's place to home with `departAt` = each compared time, same options. "Leave now" sends no time, because TomTom documents `now` as the default departure. The next occurrence's forecast asks the same way for its own date and times. |
| Leaving now, once the ideal arrival has passed | Routing API v1 Calculate Route | From home to the destination with no time (TomTom's default, now), compared with the start. |
| Route traffic (Trip tab) | (calculated, from the same Calculate Route answer) | The drive time compared with TomTom's `noTrafficTravelTimeInSeconds` for the same route; see "Trip tiles are the app's own levels" below. No extra request. |
| Traffic within 5 to 50 miles of home (Trip tab) | Traffic API v5 Incident Details, `GET /traffic/services/5/incidentDetails` | The radius is a slider, 5 to 50 miles in steps of 5 (default 15), applied when the drag ends. One request per refresh up to 25 miles, with a bounding box (`bbox`) around home (about 2,300 km² for 15 miles); above 25 miles, 4 requests per refresh, because one request may cover at most 9,000 km² (our margin under TomTom's 10,000 km² limit) and the circle's square passes that at about 29 miles. The planner cuts the square into the fewest equal boxes (2 by 2 here) that each fit, sends them one at a time through the shared gate, and merges the answers, dropping repeats by incident id (an incident that crosses a seam comes back from two boxes and counts once). If any box fails the whole refresh fails: the last good answer is kept and marked out of date, so a partly covered area is never shown as complete. Each request has `timeValidityFilter=present` and only the fields it reads. The circle is the app's own: an incident counts when its nearest point is within the radius. Each of the three city rows then takes the worst counted incident within 5 miles of its reference point, from the same answer (no extra request). Quota 2,500 requests a month: about 2,500 refreshes at 25 miles or less, about 625 above 25 miles. |
| Names of the three nearby cities (Trip tab) | Search API v2 Reverse Geocode, `GET /search/2/reverseGeocode/{lat},{lon}.json?entityType=Municipality&radius=4000` | TomTom has no request that returns the cities near a point, and Reverse Geocode answers with at most one municipality. So the app asks about home and about eight points on a ring around it (60 % of the radius out: 3 miles for 5, 9 for 15, 30 for 50), 9 requests one after another through the shared gate. Home's own municipality is dropped, repeats are merged, and the three nearest by straight-line distance stay. TomTom's `position` is not documented as the city's center, so it is only a reference point (used when valid and within the radius, otherwise the probed point) and the app never calls it the center. Once per home and radius per app run, in memory only, never repeated by a plain refresh, the tick, or returning to the app; a failed attempt is repeated only by the refresh button or after a key change. Allowance 20,000 requests a month, so one discovery costs 9 of them; every new radius is a new discovery, which is why the slider applies a radius only when the drag ends (or a second after the last VoiceOver adjustment), not on each step. |

- **Live, forecast, history, or fallback.** TomTom's Calculate Route takes into account current
  traffic and "the typical road speeds on the requested day of the week and time of day", and
  documents no cutoff for live traffic. Every number carries one of four labels:
  - **LIVE**, "Live traffic": the trip leaves within the hour.
  - **FORECAST**, "Traffic forecast": a later trip whose answer includes TomTom's time-of-day
    traffic time (`historicTrafficTravelTimeInSeconds`, sent for `computeTravelTimeFor=all`),
    so the travel time is TomTom's prediction for that weekday and time.
  - **HISTORY**, "Your recorded drives": drives home the person recorded after earlier
    occurrences (see Leave time below). They are observations, never TomTom data.
  - **FALLBACK**: a later trip whose answer has no time-of-day traffic ("Fallback: typical drive
    time"), the last estimates kept when an update fails (also OUT OF DATE, with the reason and
    Try Again), or recorded drives standing in when TomTom has nothing (a duration only, never
    a recommended time).

  On the Trip tab the tile shows only the badge (LIVE, FORECAST, or FALLBACK, and OUT OF DATE
  beside it when it is). The info sheets say what each means; forecasts and fallbacks name the
  day they are for ("This estimate is for Tomorrow") and every estimate shows "Updated 2:14 PM"
  there. Elsewhere (details, editor) the labels stay on the cards. Leave times are cut to the minute and drives and arrivals
  round up, so leave + drive = arrival on screen, never earlier than TomTom says.
- **Traffic around home asks rarely.** The free Incident Details quota is 2,500 requests a month,
  so the answer is asked for only while the Trip tab is on screen: when it appears or is chosen
  again, when the app comes back to the foreground with it showing, when home or the radius
  changes, and with the refresh button or Try Again. A plain ask does nothing while the answer is
  under 10 minutes old or a request is in flight. The minute tick never asks. After offline,
  timeout, server, or unreadable failures it waits a minute before asking again; after a key
  problem, or a request TomTom turned down, it waits for you (the refresh button, a new key, home,
  or radius), so a broken setup cannot spend the quota. Dragging the radius slider changes only its
  label; the new radius is applied, and asked for, once, when the drag ends. Going
  back to a radius already answered shows an answer that is already current without a new
  request. A refresh costs 1 request up to 25 miles and 4 above, which the traffic tile's info
  sheet says ("Above 25 mi this uses 4 TomTom requests per refresh." when it applies, plus the
  monthly allowance), and the refresh is all or nothing across those boxes. The answer is in memory only: never
  written to disk, dropped when the key is removed, and asked for again after a relaunch. A 403
  from this API is shown as "Traffic is not enabled for this key" (the key is valid but the Traffic
  product is off), not as a rejected key.
- **City names are found once.** Nine Reverse Geocode requests run one at a time the first time
  the Trip tab needs them for a home and radius, and the answer is kept in memory for the rest of
  the run, even when it found no city. Moving to another radius asks again only for a radius
  not asked yet (9 requests, so applying the radius on release matters). A rate-limit pause delays them and a removed key drops them. If they fail, the
  rows become honest compass directions ("Northeast of home") with a note and the traffic
  headline stays as it is.
- **Trip tiles are the app's own levels.** Route traffic: green when the drive is under 2 minutes
  or under 15 % slower than with no traffic, yellow under 40 % and under 15 minutes, red
  otherwise, gray when TomTom sent no no-traffic time; for a later trip it is labeled as the usual
  traffic for that day and time, not live. Area traffic: each city row (and the whole radius) takes
  the level of its worst reported incident (for a row, within 5 miles of its reference point): none, minor or unknown is green ("No or light
  traffic"), moderate is yellow, major is red, and a closure or open-ended delay is yellow with a
  closure note. No incident counts or delay sums feed the level, and "No reported incidents" never
  says free flowing, because the API lists incidents, not speeds. Only incidents inside the radius
  around home were asked for, so when a row's 5 miles reach past it the empty wording adds the
  limit ("No reported incidents near Davis within 15 mi of home"), which at 5 mi is nearly every row. Color always comes with a symbol
  and a word.
- **No "Open in TomTom".** TomTom does not officially document a URL scheme or link that opens
  TomTom GO (or its web planner) with a destination, so the app shows the route and travel
  information itself and says so in the details sheet.
- **The map** is now only the small MapKit route preview in an activity's details; TomTom's route
  and markers are drawn on it. TomTom's terms have no clause against that. Showing TomTom raster
  tiles instead is possible later (Map Display API through an `MKTileOverlay`) but needs the key
  for the map to appear at all. The Trip tab itself has no map.
- **Terms that shaped the code:** results may not be stored beyond their cache headers, so
  travel times and traffic incidents live in memory only and are asked for again after a relaunch; "©TomTom" is shown
  next to routes, times, and search results (on the Trip tab, in the info sheets rather than on the tiles, at Kyle's request); free use counts as evaluation use; turn-by-turn
  navigation is not part of the service.

What each TomTom outcome looks like (the schedule is never touched by any of them):

| Outcome | Shown | Action |
|---|---|---|
| No key | TomTom is not set up (once, in the Leave time card; the next-occurrence card only says "No traffic forecast yet") | Open Settings |
| 401/403 | TomTom rejected the API key (for the traffic tile, a 403 says "Traffic is not enabled for this key") | Open Settings |
| 429 | Request limit reached (also for times not asked during the 60 s pause, instead of a spinner) | Try Again (automatic requests pause 60 s) |
| No route / not near a road | No driving route found / Location is not near a road | Check the destination or home |
| Offline, timeout, 5xx | You are offline / did not answer in time / unavailable | Try Again; the minute tick also retries |
| A failed update of an earlier estimate | The earlier time, marked OUT OF DATE, with "Updated 2:14 PM" and the reason | as above |
| Every compared time home failed the same way | That reason once, in the Leave time card, also under the last estimates when they are kept (OUT OF DATE, labeled fallback); recorded drives for similar days, if any, as labeled fallback | as above; Try Again asks about every failed or out-of-date time |
| Some compared times failed | Each failed row says why ("Not updated: …" when an earlier estimate is kept); the recommendation uses the rest | Try Again above the list |
| The Trip tab's trip fails | One message above the tiles (the same wording as above), the tiles dimmed with a dash; an earlier estimate stays, marked OUT OF DATE | as above |
| The traffic around home fails | The same kind of message inside the traffic tile; the last good answer stays, marked OUT OF DATE, with the reason | Try Again (forced) where the issue can pass, Open Settings for a key problem |
| City names fail while the traffic is fine | The rows are directions from home with "City names unavailable (you are offline). Showing directions instead." (or the matching reason); the headline and levels are unchanged | Try Again (forced; it is the only thing that asks again) or Open Settings for a key problem |
| Fewer than three cities found, or none | The cities found first, then directions, with "N more directions had no named city." or "No named city was found nearby. Showing directions instead." | none needed |

Every answer is keyed to its trip (origin, destination, and the arrival, departure time, or
"now") and carries a request token, so a late answer for an earlier version of an edited
activity, or for a compared time that is no longer in the window, can never replace the current
one.

## UI check mode (Debug builds only, not real data)

To see the screens for each TomTom outcome without a key, launch with
`WAIT_IT_OUT_TOMTOM_STUB` set to `routes`, `typical`, `offline`, `no-route`, `rate-limited`, or
`bad-key`. `routes` includes TomTom's time-of-day comparison times, so later trips show as
FORECAST; `typical` leaves them out, so they show as FALLBACK. Stub drives are longer around 8 AM
and 5:15 PM on weekdays, easing by 6:15 PM, so the sample lab's Leave time card shows waiting
paying off and the morning class shows leaving now:

```bash
SIMCTL_CHILD_WAIT_IT_OUT_TOMTOM_STUB=routes xcrun simctl launch "iPhone 17" com.example.waititout.dummyui
```

The Trip tab's traffic tile gets a fixed set of 17 made-up incidents (ids and roads that say
"Stub", descriptions that start "Stub data") at fixed bearings and distances from the sample
home, 0.3 to 45 miles out, in the documented Incident Details response shape. A request gets
only the incidents that touch its bounding box, as the real service does: one box up to 25
miles, four boxes above (each gets its part, and the one incident that crosses their seam is
returned twice, so the app's merge has something to drop). A larger radius therefore counts more
incidents and the colors change as the slider moves. City names are made up for the nine Reverse
Geocode requests: the home point answers "Elk Grove, CA"; a point 2 to 40 miles out on one of
the eight compass bearings (so any radius) answers Sacramento (north), Rancho Cordova,
Rancho Murieta (east), Galt, Lodi (south), West Sacramento, or Davis (northwest), and the
southwest point answers with no result. Expect this off-peak, with the three rows listed south,
north, east and G, Y, R for green, yellow, red:

| Radius | Requests | Incidents counted | Rows |
|---|---|---|---|
| 5 mi | 1 | 4 | Davis (northwest) G, Galt (southeast) R, Rancho Cordova (northeast) Y: the towns would lie past 5 miles, so the rows are the probe points 3 miles out |
| 10 mi | 1 | 9 | Lodi R, Sacramento Y, Rancho Murieta R |
| 15 mi | 1 | 10 | Lodi G, Sacramento Y ("your route" with the sample campus), Rancho Murieta R |
| 25 mi | 1 | 12 | Lodi R, Sacramento Y, Rancho Murieta G |
| 30 mi | 4 | 13 | Lodi R, Sacramento Y, Rancho Murieta G |
| 50 mi | 4 | 17 | Lodi G, Sacramento Y, Rancho Murieta R |

The other radii mix these, and the headline is red at every radius. The stub also has a road
closure to the southeast (counted from 10 miles up; no row shows the closure mark in the default
stub, the headline does) and a lane closed near home. Around weekday rush hours the west turns
red, and the lane closure near home gets worse. The stub answers only the sample home's own
nine points, so any other home gets no city names, which shows the directions-only state.
`offline`, `rate-limited`, and `bad-key`
answer the traffic and city requests with those errors too.

Answers are canned in TomTom's documented response format and go through the real TomTom
clients. Every screen shows a purple "UI CHECK ... not real" banner, and every Trip info sheet
opens with a purple notice that the answers are stubbed, search results say "not a
real place", and Release builds do not contain the stub. `WAIT_IT_OUT_STORAGE_FOLDER=SomeName`
uses a separate, empty storage folder.

## What the app does

- **Home (Trip tab, formerly Map):** a scrolling screen of tiles instead of a map, under a
  "Today · Sun, Nov 29" capsule with an info button and a refresh button (which asks again for the
  trip and the area). The tiles carry only their main features, all at body size or larger;
  everything else (sources, update times, rules, legends, footnotes) is in the info sheets
  below:
  - **Next trip:** title, "Tomorrow · starts 9:00 AM · Sample campus", a SAMPLE badge for sample
    data, and Details and Calendar.
  - **Best time to leave:** the leave-home time large (ideal arrival minus TomTom's drive time,
    nothing else) with a countdown ("in 25 min", "now", "5 min ago"), and a LIVE / FORECAST /
    FALLBACK badge (plus OUT OF DATE) in the header. Once the ideal arrival has passed it says
    "Leave now". The missed-target warning stays on the tile.
  - **ETA:** "Arrive" with the time, "12 min drive · 7.2 mi", and "Leaving now: about 10:18 PM"
    when the leave time is within two hours; after the ideal arrival, "Arrive about" and how
    that compares with the start.
  - **Route traffic:** green, yellow, red, or gray as a symbol, a word, and a three-segment meter
    for how much slower the drive is than with no traffic; the badge says whether it is live or
    the usual traffic for a later trip (the sheet has the delay in minutes and the rule).
  - **Traffic within N mi of home:** a radius slider (5 to 50 mi in steps of 5, remembered,
    default 15 mi) labeled "Radius: 15 mi"; dragging it changes only that label, and the radius
    is applied once when you let go (VoiceOver adjusts it in 5 mile steps, speaks "15 miles",
    and applies the radius one second after the last adjustment, so a run of swipes asks only
    once). The tile title and every "within N mi" text follow the applied radius. Below the
    slider: the worst level in the radius with what it is based on ("Based on the worst of 3
    reported incidents within 15 mi") and a "Closure reported" mark, then three full-width rows
    in one column, the three nearest cities: the name large ("Davis, CA"), a line like "NW ·
    12 mi from home", the level as a symbol and a word on a green, yellow, or red fill, a
    "Closure reported" mark, and a "Your route" mark on the row near the destination. The
    header badge is LIVE or OUT OF DATE. While the names are being found the rows are gray
    skeletons ("Finding nearby cities…"); with fewer than three cities found, or no names at
    all, the remaining rows are directions from home ("Northeast of home") with a note and, when
    it helps, Try Again or Open Settings; without a key the rows are dashes. It is conditions
    right now, never a prediction.
  - **Info sheets** (the "i" in the header next to the refresh button, and one in the header of
    Best time to leave, ETA, Route traffic, and Traffic within N mi; each is at least 44 points,
    read "About ..." by VoiceOver). A sheet opens at a medium height and can be pulled to full,
    scrolls, has a Done button, and follows Dynamic Type, light, and dark. The tile sheets have
    sections for what it shows, the values right now, how it is worked out, the source
    ("©TomTom"; the Trip screen also ends with one line, "Routes, travel times and traffic
    ©TomTom") and when it was updated, and what LIVE, FORECAST, FALLBACK, and OUT OF DATE
    mean; the route sheet adds the colors and the meter and the rule; the traffic sheet adds the
    radius and what it costs (1 request up to 25 mi, 4 above, 9 for the city names, with the
    monthly allowances), the worst incident with its road, stretch, delay, and distance, each
    city's own worst incident, the legend of colors, "Your route" and "Closure reported", the
    rules (this app's own, 5 mi around a city's reference point, which is not an exact city
    center), that conditions are right now and not a forecast, and that answers are kept in
    memory only. The whole-screen sheet has all of that grouped by tile, and adds "+N more this
    week", the reminder preview with its "Preview only - no system notification will be sent."
    line, and when TomTom is asked. In a UI check build every sheet starts with a purple notice
    that the answers are stubbed. Sheet wording comes from the package where it exists
    (`TrafficInfoText` holds the new sentences, built from the constants the rules use).
  - Also handled: not loaded yet, an empty schedule (Add Activity, Load Sample), no trip in
    the next 7 days, no key (one message with Open Settings, tiles dimmed with a dash), loading,
    out-of-date answers, every TomTom issue with the recovery that fits it, an ideal arrival that
    has passed, and a destination at home. Text sizes up to the accessibility sizes reflow to one
    column; the city rows simply grow and stack their level under the name.
- **Calendar:** a Day / Week / Month switch in the toolbar, previous and next, and Today in every
  view. Day keeps the hourly timeline (press, hold, and drag to create); Week shows Sunday to
  Saturday in seven columns; Month shows a grid with activity dots and the selected date's list.
  The selected date is kept when switching views, and the chosen view is remembered.
- **Details:** tapping an activity opens its details with a blue Edit button, then **Leave time**,
  **Next occurrence** (for a weekly series), **Route home**, and Timing. Opening the details, and
  coming back to the app with them open, asks TomTom again about anything more than five minutes
  old; with them open, leaving now and the next half hour are refreshed every 5 minutes.
  - **Leave time** (it replaced the earlier "Leave home" and "Leave activity" cards): a changing
    traffic forecast for the drive home, from the activity's place to home, shown as the route
    evaluated ("Sample campus → Sample home · 7.2 mi"). The activity's end is the reference, not
    a fixed departure: by default it compares leaving every 15 minutes from one hour before to
    one hour after the end (a class ending at 9:50 AM: 8:50 to 10:50 AM), but only from once you
    are there, its ideal arrival (a 9:00 to 9:50 class with an 8:15 arrival compares from 8:50;
    times before 9:00 say "Requires leaving early, before it starts"). It leads with the
    recommendation:
    "Estimated best window: 10:05–10:20 AM" (the suggested time and the times right after it
    whose drives are within two minutes), "Leave now", or "Estimated best time: About 10:05 AM";
    then the estimated drive and arrival home, leaving right away next to the alternative that
    matters, and the trade-off: "Waiting about 15 minutes after it ends may save 8 minutes of
    driving. You'd get home about 7 minutes later." Leaving right away is the default; waiting
    (or leaving early) is suggested only when it saves at least 5 minutes of driving and at
    least a minute for every 5 minutes of waiting, within the longest wait the person set. It
    says it is the best estimate among the times compared, not a guaranteed best time, and that
    leaving earlier, now, or later is up to them. Every compared time is under "Compare N
    departure times" with its drive, arrival, difference from leaving right away, label, and
    "Requires leaving early" or "Past your wait limit"; recorded drives for similar days follow.
    **Your preferences** holds the window (Compare from, Compare until), the Longest wait (Don't
    wait to 3 hours, default 1 hour), and Allow leaving early (per occurrence, in memory; it also
    offers Leave now during the activity). The window and wait limit are remembered for every
    activity; new traffic, the clock, or the window moving never changes them. As time passes
    the card follows the clock: passed times disappear and are never suggested, Leave now joins
    at the end, and once the window has passed it moves forward on its own (now through as long
    after now as the window reaches past the end), so it never ends in an "activity ended"
    message. Times past midnight name their day and the repeated hour of a fall-back night
    names its zone, in the list and the window alike. The footer says it updates only while the
    screen is open and when you come back, not in the background.
  - **Next occurrence:** a weekly series' next scheduled occurrence by its real date (skipped
    dates and occurrences changed on their own count) with its own estimated window, in its own
    section: TomTom's forecast for that date's departures from its end through the window's
    part after the end, never today's live traffic, plus "Your recorded drives on Wednesdays
    around 9:50 AM: 21–26 min, typically 23 min (3 drives)" or "No recorded drives for similar
    days and times yet." It is asked again hourly while the app is open, every 10 minutes within
    2 hours. A Show button opens that occurrence.
  - **Recorded drives:** once an activity has ended, "Record Your Drive Home" takes when you left
    and got home (prefilled with the end and the current time, never with an estimate). Checked
    (not before the ideal arrival or start, within 12 hours of its end, 1 minute to 4 hours, not
    in the future), saved in its own file, one per occurrence, editable and deletable; Settings > Drive
    history shows the count and deletes them all. History matches the same route (within 300 m
    at both ends), the same weekday of the occurrence (else weekdays or weekends), and departures
    within 30 minutes of the compared times, from the last 180 days, in the activity's own time
    zone. Why recorded and not automatic: TomTom's terms forbid storing its results or building a
    database from them (§11.4 and §11.6.1 of the developer terms, read 2026-11-06), and the app
    asks for no location permission, so observations are the person's own entries.
  - **Route home:** the route the Leave time card evaluates, on a small map.
  - The trip home assumes you are at the activity; the app asks for no location permission.
- **Arrival passed:** once the next trip's ideal arrival has passed, the Trip tab shows leaving now
  against the start (and the details show that route) instead of "nothing to calculate".
- **Editing:** title, destination (campus or TomTom search), date, start and end (an end at or
  before the start means the next day), time zone, ideal arrival, and weekly repeat. For a
  repeating activity, Edit asks "This Occurrence Only" or "All Occurrences"; changing one
  occurrence leaves every other one untouched. Errors block saving; an ideal arrival after the
  start is a warning. Unsaved changes are protected: swiping the sheet away is blocked and Cancel
  asks before discarding.

## Code layout

```
WaitItOutDummy/             SwiftUI views only (App, Trip tab: TripTab, TripTiles, TripAreaTile,
                            TripInfoSheet and TripInfoSections for the info sheets;
                            RouteMap for the details' route preview; Calendar, Week and Month,
                            Details, LeaveTimeCard, NextOccurrenceCard, RecordedDriveViews,
                            Editor, Pickers, Settings, UICheckStub for Debug)
Packages/WaitItOutCore/
  Sources/TomTomKit/        TomTom REST clients: Calculate Route, Fuzzy Search, Traffic Incident
                            Details (TomTomTrafficClient, TrafficIncident), Reverse Geocode
                            (TomTomReverseGeocodeClient, Municipality), request gate, error
                            mapping, key redaction. Foundation only.
  Sources/WaitItOutCore/    Model and logic: Activity (wall-clock times in its own time zone),
                            OccurrenceExpander, ActivityDraft and ActivityValidator,
                            CalendarNavigator, DayTimelineLayout (from the fragment),
                            OverlapLayout, DepartureCalculator, EstimateFreshness, CommuteIssue,
                            TrafficLevel and RouteTraffic (Commute/TrafficLevel.swift),
                            AreaTrafficSummarizer and TrafficRadius (Commute/AreaTraffic.swift),
                            CityProbeRing and NearbyCitySelector (Commute/NearbyCities.swift),
                            CityTrafficSummarizer and CityRow (Commute/CityTraffic.swift),
                            TrafficInfoText (Commute/TrafficInfoText.swift: info sheet sentences),
                            CityDiscoveryIssue, TrafficIssue, WaitItOutModel+AreaTraffic
                            (refresh policy), WaitItOutModel+CityDiscovery (city names),
                            ReturnPlanner (compared times, moving window, forecast times),
                            LeaveTimeAdvisor, LeaveTimeText, WaitLimit, and the card states
                            (Commute/LeaveTime.swift), RecordedDrive and DriveHistory
                            (Commute/DriveHistory.swift), ActivityPhase, FileScheduleStore,
                            Keychain key store, WaitItOutModel (+Trips: outbound status, leave
                            time plan, next-occurrence forecast; +Drives: recorded drives).
  Tests/                    TomTomKitTests, WaitItOutCoreTests
```

- **Time zones and daylight saving:** times are wall-clock times in the activity's zone, so a
  9:00 AM class stays at 9:00 AM across clock changes. A skipped time (2:30 AM on a
  spring-forward day) starts at the first instant after the gap and the editor warns; a repeated
  time uses its first occurrence. The calendar shows campus time; 23- and 25-hour days keep
  proportional hour rows.
- **Recurrence:** a weekly series stores its first date and weekdays. Changing one occurrence
  skips that date in the series and adds a one-time activity linked back to it; deleting one
  occurrence only skips the date; deleting the series also deletes occurrences changed on their
  own.
- **Saved files:** `Application Support/WaitItOutUX/activities.json`, `preferences.json`, and,
  once a drive is recorded, `recordedDrives.json`, format 2. The trip-home window and the wait
  limit are preferences fields that decode on their own: a missing or unoffered value falls back
  (one hour either side, a one-hour wait) without touching other settings. Recorded drives hold
  only what the person entered (times, places, the occurrence, the zone); a drive that could not
  happen makes the file damaged, which is protected like the others. Format 1 files (the CSC131UX prototype's) are read and converted without changing
  times or destinations; their test-commute duration and scenario are retired, shown once in
  Settings, and never turned into a TomTom estimate. An unreadable or newer file is never
  overwritten until Settings > Saved data > Keep a Copy and Start Over renames it.

## Tests

```bash
cd Packages/WaitItOutCore && swift test
```

488 tests: 360 for the model and 128 for the TomTom clients. All of them use stubbed
transports: none talks to TomTom.

- Info sheet text (`TrafficInfoTextTests`, 11 tests): the request-cost sentence matches the area
  planner (1 up to 25 mi, 4 above, nothing invented near a pole), the city lookup is 9
  requests, the 5 mi reach, the route thresholds, the freshness lifetimes, and the wording
  that never says "free flowing" or "TomTom rating".
- Model (editing, cancel, unchanged edits, this occurrence vs series, deletes, failed writes,
  relaunch, calendar navigation, Day/Week/Month titles and month grids, recurrence across
  daylight saving, overnight activities, validation, departure math, freshness, stale answers,
  every TomTom failure state, missing key, rate limits, offline with an earlier estimate, home
  changes, persistence and format-1 conversion, files never containing estimates or the key).
- Leave time (2026-11-06, in `LeaveTimeAdvisorTests`, `DriveHistoryTests`, `ModelLeaveTimeTests`,
  and the updated `ReturnTripTests` and `ModelTripForecastTests`): the brief's 8:50 to 10:50 AM
  window for a class ending at 9:50; the window from the ideal arrival, with times before the
  start marked; waiting suggested only when it saves enough (5 minutes, and a minute per 5
  minutes waited), leaving now otherwise; the window of similar drives, broken by a time
  without an estimate; the wait limit; leaving early only once allowed (also leaving now during
  the activity) and only when it beats waiting; never a passed departure; no advice until
  leaving right away has an answer; out-of-date estimates labeled with the oldest update;
  wording ("Estimated best window: 10:05–10:20 AM", "Waiting about 15 minutes after it ends may
  save 8 minutes of driving. You'd get home about 7 minutes later.", the best-estimate
  qualifier); the repeated hour of a fall-back night; the clock moving the advice; the window
  moving forward on its own after it passes; window and wait limit remembered, choices kept as
  traffic changes; the next occurrence forecast for its own date (never live, never today's
  traffic) and asked again hourly; recorded drives (validation, same route / weekday / time of
  day / zone, weekday fallback, midnight wrap, age, own file, damaged file protected, never a
  TomTom field); missing history; labeled fallback when offline; the setup message in one card
  only; times not asked during a rate-limit pause; every TomTom failure with its recovery; stale
  estimates with Try Again; the 5-minute refresh with details open (and none once closed); the
  refresh on returning to the app; a class in another time zone shown in campus time.
- Trip forecasts and the trip home (2026-11-05): LIVE/FORECAST/FALLBACK rules; leave-at and
  leave-now math; the comparison window (default, adjusted, half-hour steps, unaligned edges,
  during and after the activity, the one-minute lead); fall-back and spring-forward windows in
  elapsed time; overnight and other-zone activities; activity phases; the next scheduled
  occurrence (skipped dates, moved occurrences, one-time activities); labels and rounding; and
  through the model: no-route / not-near-a-road / offline failures with Try Again, failures
  kept visible next to old estimates, no key, the five-minute refresh on opening, a new home or
  campus moving the trip home, and an edit moving the window.
- Trip tiles (2026-11-29): the route traffic levels and their thresholds; the Incident Details
  client (request URL and bounding box with the longitude scaled by latitude, the documented
  response shape, tolerant parsing that drops only an unusable incident, a body without an
  `incidents` list being unreadable and not "no incidents", HTTP 403 as "not enabled", the
  gate and key redaction); the compass sectors (including a bearing just under an edge); the
  circle applied to the box; the worst-incident level rule and the closure note;
  the model's refresh policy (only while the Trip tab is shown, 10-minute answers, one minute
  before a retryable failure is retried, key problems waiting, no request in a cooldown, late
  answers for an old home or radius never shown, the last good answer kept, key removal); the
  radius saved in preferences (see the radius slider paragraph below). The SwiftUI tiles themselves have no automated tests (see Not in
  this prototype).
- Radius slider and several boxes (2026-11-30, in `TrafficAreaPlanTests` and
  `ModelMultiBoxTrafficTests`, plus the updated radius and persistence tests): the radius as a
  validated whole-mile value (5 to 50 in steps of 5, the same one-integer saved form, a saved
  7, 0, -5, 55, 12, or malformed value falling back to 15, slider positions snapping and
  clamping); the planner (box count for every radius, every box at most 9,000 km² from latitude
  -60 to 80, the fewest boxes that fit, exact shared seams and area sums, the circle's rim and
  grid points covered, the antimeridian, no plan near a pole, one box equal to the single
  query); merging (repeats dropped by id, the 500-incident cap on the merged list); the model
  (1 or 4 requests per refresh sent one at a time, only in-radius incidents counted and an
  incident in several boxes counted once, all or nothing when a box fails, on a first failure,
  and on a rate limit, key removal stopping the boxes still to ask, one incident and nine city
  requests per new radius, none for a radius already answered or set again, the tick never
  asking, the cost sentence).
- Nearby cities (2026-11-29): the Reverse Geocode client (request URL, `entityType` and radius,
  403 as a rejected key, key never in a failure, the shared gate; tolerant parsing: no result is
  not an error, a bad position or box is dropped and the city kept, a missing state is allowed,
  an unreadable body is an error); the probe ring (eight points at 60 % of the radius, north
  first and clockwise, longitude scaling, the antimeridian, a pole); choosing three cities
  (home's own municipality dropped, repeats merged, whole-meter distance order with name ties,
  TomTom's position used only when valid and in the radius, directions spread around the
  compass); city traffic (worst magnitude within 5 miles, a closure as yellow plus a flag, a
  row never worse than the headline, one "your route" row at most); the model's discovery
  (exactly nine requests, one at a time, home first, once per home and radius, not repeated by a
  plain or forced traffic refresh after success, stale and stray answers ignored, a failure
  leaving the headline alone, each failure's wording, a 429 stopping the rest and starting the
  cooldown, cancellation, key change and removal, nothing persisted).
- TomTom clients: request URLs and encoding (including `departAt` and leave now), documented
  response parsing, error mapping for each status and engine code, key redaction, request
  spacing and the 429 cooldown, and passed departures sending nothing.

Every new leave-time rule was also checked by breaking it on purpose (31 changes, from "waiting
always worth it" to "drive shown before it is saved"); each made a named test fail. The first run
found two gaps (a route check and the rate-limit pause were not tested on their own); both now
have tests. Earlier, 30 such changes covered the 2026-11-05 rules.

## Validation status

### 2026-11-30 (info sheets; small text removed from the Trip tiles)

| Check | Result |
|---|---|
| `swift test` in `Packages/WaitItOutCore` (macOS), 2026-11-30 | 488 tests (360 + 128), 0 failures (11 new, in `TrafficInfoTextTests`) |
| `xcodebuild build` of the app for the iPhone 17 simulator, 2026-11-30 | succeeded; no compiler warnings printed (only Xcode's "Supported platforms ... is empty" notice) |
| The tiles at body size or larger, the info buttons (44 point targets, "About ..." labels), the sheets (medium and large, Done, scrolling, light and dark, accessibility text sizes), the header layout of two side-by-side tiles at the smallest iPhone width, VoiceOver | **Not verified**: the app was not launched and nothing was looked at; only the build and the package tests were run. The one-column threshold moved from the xxxLarge to the xLarge text size to make room for the larger tile titles, unseen. |
| Small text still on the Trip screen | The status badges and the UI check banner (both caption-sized by design), and the issue messages and loading text from the shared issue and loading rows (footnote and subheadline), which the Calendar and details use as well |

### 2026-11-30 (radius slider, 5 to 50 miles)

| Check | Result |
|---|---|
| `swift test` in `Packages/WaitItOutCore` (macOS), 2026-11-30 | 477 tests (349 + 128), 0 failures |
| `xcodebuild build` of the app for the iPhone 17 simulator, 2026-11-30 | succeeded; no compiler warnings (the build prints only Xcode's "Supported platforms ... is empty" notice and the AppIntents metadata note) |
| The stub's traffic and city answers through the real clients, planner, merge, selector, and row builder (a scratch package outside this folder compiling `UICheckStub.swift`, sample home, off-peak, clock Monday 2:05 PM Pacific; not part of the test suite) | Every radius 5 to 50: 1 request up to 25 miles and 4 above; incidents counted 4, 9, 10, 12, 12, 13, 14, 15, 16, 17 for 5, 10, ... 50; boxes at 30 miles returned 4, 5, 4, and 6 incidents, merged to 14 (repeats dropped), 13 counted; rows as in the table in the UI check section (5 mi Davis light, Galt heavy, Rancho Cordova moderate; 15 mi Lodi light, Sacramento moderate, Rancho Murieta heavy; 25 mi heavy, moderate, light; 50 mi light, moderate, heavy). The weekday rush-hour branch was not exercised. |
| The slider in the simulator (dragging, release applying once, VoiceOver adjusting in 5 mile steps, the 44 point height, light and dark, accessibility text sizes, the smallest iPhone width) | **Not verified**: the app was not launched for this change; only the build, the package tests, and the scratch check above were run |
| Live TomTom Incident Details requests with a box of 9,000 km² or the 2 by 2 split, with a real key | **Not verified**: no key; the 9,000 km² margin and the quota figures are the documented ones, not observed |

### 2026-11-29 (three city rows replace the compass grid)

| Check | Result |
|---|---|
| `swift test` in `Packages/WaitItOutCore` (macOS), 2026-11-29 | 447 tests (330 + 117), 0 failures |
| `xcodebuild build` of the app for the iPhone 17 simulator, 2026-11-29 | succeeded, no compiler warnings |
| The stub's city and traffic answers through the real clients, selector, and row builder (a scratch package outside this folder compiling `UICheckStub.swift`, sample home, destination = sample campus, off-peak; not part of the test suite) | 10 miles: Lodi (light, minor road works nearby), Sacramento (moderate, your route), Rancho Murieta (heavy); 15 miles: Lodi (light, "No reported incidents near Lodi"), Sacramento (moderate, your route), Rancho Murieta (heavy); the home point answered Elk Grove and was dropped, the southwest point returned no result; with no names the rows are North, East, and South of home. The stub's weekday rush-hour branch was not exercised. |
| The three rows in the simulator (light and dark, accessibility text sizes, VoiceOver, the smallest iPhone width, the skeleton, note, and failure states) | **Not verified**: the app was not launched for this change; only the build and the checks above were run |
| Live TomTom Reverse Geocode requests with a real key | **Not verified**: no key; the parser was built from TomTom's documentation, not from a captured answer, and the 20,000-a-month allowance is the documented figure, not one observed |

### 2026-11-29 (Trip tiles, earlier the same day, with the compass grid it replaced)

| Check | Result |
|---|---|
| `swift test` in `Packages/WaitItOutCore` (macOS), 2026-11-29 | 366 tests (270 + 96), 0 failures |
| `xcodebuild build` of the app for the iPhone 17 simulator, 2026-11-29 | succeeded, no compiler warnings |
| The stub's traffic answer through the real traffic client and summarizer (a scratch package outside this folder, 10 and 15 miles, off-peak, and once with the rush-hour branch forced on; the clock check that switches it on was not exercised) | parsed; heavy northeast, moderate east, closure southeast (yellow), light elsewhere, the northwest incident only at 15 miles, the sample campus beyond the radius at 10 miles and in the north sector at 15; forced rush hour: north, home, and northwest moderate, northeast, east, and west heavy; not part of the test suite |
| Trip tiles in the simulator (light and dark, accessibility text sizes, VoiceOver, the smallest iPhone width) | **Not verified**: the app was not launched for this change |
| Live TomTom Incident Details requests with a real key | **Not verified**: no key; the traffic parser was built from TomTom's documentation, not from a captured answer, and a 403 meaning "Traffic is not enabled for this key" is the documented reading, not one seen live |

### 2026-11-06, macOS with Xcode 27.2

| Check | Result |
|---|---|
| `swift test` in `Packages/WaitItOutCore` (macOS), 2026-11-06 | 242 tests (181 + 61), 0 failures, 5 runs in a row |
| `xcodebuild test` of the package (scheme `WaitItOutCore`) on the iPhone 17 simulator, iOS 27.2, 2026-11-06 | 242 tests, 242 passed |
| Deliberately broken leave-time rules (2026-11-06) | 31 of 31 caught by a named test |
| `xcodebuild build` of the app for the iPhone 17 simulator, 2026-11-06 | succeeded, no warnings |
| Walkthrough in the simulator, 2026-11-06 (UI check `routes`, `offline`, and no key) | Today's ended class: Leave time with the route (Sample campus → Sample home), "comparing now through 12:32 PM" (moved forward on its own), Leave now (LIVE) against Wait 12 min, the trade-off and best-estimate lines, the minute tick updating Leave now; Compare 5 departure times; Record Your Drive Home (prefilled with the end and now, saved, kept after relaunch, Edit and Save closing cleanly); Next occurrence on its real date (Mon, Nov 9) with FORECAST and, after recording, "HISTORY Your recorded drives on weekdays around 9:50 AM: 44 min (1 drive)"; Route home. Tuesday's lab: "comparing 4:15–6:15 PM", "Estimated best time: About 6:15 PM", leave when it ends (59 min) against Wait 1 hr (37 min), "may save 22 minutes ... about 38 minutes later". Monday's class: "comparing 8:50–10:50 AM". Offline: You are offline, Try Again, and FALLBACK + HISTORY recorded drives with no time recommended. No key: one "TomTom is not set up" with Open Settings; the next card only "No traffic forecast yet". Dark mode at an accessibility text size: nothing truncated (after fixes). |
| Live TomTom requests with a real key, 2026-11-06 | **Not verified**: still no key. The leave-time requests use the same Calculate Route call as before (`departAt` or leave now). |

Earlier results (2026-11-05):

| Check | Result |
|---|---|
| `swift test` in `Packages/WaitItOutCore` (macOS) | 197 tests (136 + 61), 0 failures |
| `xcodebuild test` of the package (scheme `WaitItOutCore`) on the iPhone 17 simulator, iOS 27.2 | 197 tests (136 + 61), 0 failures |
| `xcodebuild build` of the app for the iPhone 17 simulator | succeeded, no warnings |
| Manual walkthrough in the simulator (UI check mode, `routes` and `typical`) | Tomorrow's class: FORECAST on the Map and in details, Leave home / Travel / Arrive adding up, Leave activity with 9 compared times, early times flagged, the recommendation highlighted, window pickers and Allow leaving early. Today's ended lab: "Ended" status, next occurrence on its real date (Tue, not tomorrow), expired window, Compare From Now with Leave now first (LIVE). An 11 PM–midnight activity: times past midnight named "Fri", the missed-target warning, then (arrival moved to 9:30 PM) the arrival-passed status with leaving now and its route, on the Map and in details. `typical`: TYPICAL labels. Dark mode, and accessibility-large text (the three figures become rows; nothing truncates). After the review fixes: Friday's 9:00 to 9:50 class compares 9:00 to 10:50 AM (8 times from 9:05), each row labeled FORECAST. |
| Earlier walkthrough (2026-11-03) | Home, Day, Week, Month, details, Edit with This Occurrence Only, save and immediate refresh, relaunch keeps edits and the chosen view, discard protection, destination search, and the routes, offline, and no-route outcomes |
| Live TomTom requests with a real key | **Not verified**: no key was available. Keyless requests to the real API returned 401, which the app maps to "TomTom rejected the API key". Whether real answers carry `historicTrafficTravelTimeInSeconds` for every later trip (FORECAST) is therefore unverified; without it the app says TYPICAL. |

## Not in this prototype

A map on the Trip tab (the tiles replaced it; the details keep a small route preview), automatic
tests for the SwiftUI tiles (there are no UI test targets, so they were checked by building only),
a gray row in a ready traffic answer (every row gets a level, so gray only means "no
answer yet"), the cities' exact centers or borders (TomTom's position is only a reference point), traffic along the route itself (the radius tile is conditions around home, and Route
traffic is the drive time against free flow), a traffic forecast (the radius tile is right now
only), moving or resizing blocks by dragging, single-occurrence edits beyond "this occurrence" (no
"this and following"), real notifications (the reminder stays a preview; nothing watches traffic
in the background, and the Leave time card says so), automatic drive detection (drives home are
recorded by hand, since the app asks for no location permission and may not keep TomTom's
results), UI test targets,
TomTom's newer Orbis APIs (Routing v1 and Search v2 are supported and not deprecated), TomTom
batch routing (each compared time is its own request through the shared request gate), the
device's location (the trip home always starts at the activity's place), and a trip-home
preview in the editor (the editor previews the trip there only).
