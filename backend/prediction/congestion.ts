/**
 * Where a route is congested right now, as stretches a client can draw on
 * the route: the wire shape of the `congestion` member of POST /route, and
 * the rules that turn a traffic service's report into it. Severity is decided
 * here and nowhere else; a client never grades traffic itself. Nothing here
 * forecasts or reads a clock: the time a report was read is passed in.
 *
 * Every offset is in meters along a path from its first point, on the flat
 * projection of util/geo.ts around that first point.
 */

import {
  bearingDegrees,
  distanceMeters,
  GeoPoint,
  projectorAround,
} from '../util/geo';
import { cumulativeDistances } from './providers/routing/routeMatch';
import {
  HEAVY_DELAY_MINUTES,
  MODERATE_DELAY_MINUTES,
  TrafficLevel,
  trafficLevel,
  TrafficReading,
} from './traffic';

/**
 * How bad a congested stretch is. A stretch lighter than moderate is never a
 * zone: it is reported, if at all, as a minor stretch.
 */
export type CongestionSeverity = 'moderate' | 'heavy';

/** A direction of travel, to the nearest quarter of the compass. */
export type CompassDirection = 'north' | 'east' | 'south' | 'west';

/** What is slowing the road down. */
export type CongestionKind = 'jam' | 'road_work' | 'closure' | 'other';

/** One congested stretch of a route. */
export interface CongestionZone {
  /**
   * The traffic service's own id for the jam when it gives one, so the same
   * jam keeps its id from one answer to the next. Otherwise made from the
   * kind and the offsets. Never repeated within one answer.
   */
  id: string;
  /** Where the zone starts, in meters along the path from its first point. */
  startMeters: number;
  /** Where the zone ends: after its start, and never past the path's end. */
  endMeters: number;
  /** How bad it is, as graded by `congestionSeverity`. */
  severity: CongestionSeverity;
  /** Extra travel time in the zone, in seconds. Null when not reported. */
  delaySeconds: number | null;
  /** The road's display name, such as "US-50 East". Null when unknown. */
  roadName: string | null;
  /** Which way the route runs through the zone. Null when it cannot be told. */
  direction: CompassDirection | null;
  /** What is slowing the road down there. */
  kind: CongestionKind;
}

/**
 * A stretch of a route with traffic too light to be a zone: one the traffic
 * service graded minor, or one with a delay of at least
 * MIN_MINOR_DELAY_SECONDS that is still short of a moderate one. Where a zone
 * cuts it in pieces, each piece keeps only its share of that delay, which
 * can be less (see resolveMinorStretches). It has every
 * field of a zone but the severity, which it never has: whether it is worth
 * showing apart from the rest of the route is decided here, and a client
 * never grades it. Its delay is null when the service graded it minor
 * without giving one. Its kind is never 'closure', since a closure is always
 * a heavy zone.
 */
export type MinorStretch = Omit<CongestionZone, 'severity'>;

/** A stretch of a route and the name of the road it follows there. */
export interface RoadStretch {
  /** Where the stretch starts, in meters along the path from its first point. */
  startMeters: number;
  /** Where the stretch ends, in meters along the path from its first point. */
  endMeters: number;
  /** The road's display name, by the same rule as a zone's `roadName`. */
  name: string;
}

/**
 * The congestion a traffic service reported on a route. An empty `zones`
 * means the service was asked and reported nothing moderate or heavy: the
 * route is confirmed clear of zones as of `checkedAt`, though it may still
 * have minor stretches. Not knowing is null in place of this object, never
 * an empty list.
 */
export interface RouteCongestion {
  /** When the traffic service was read, as an ISO-8601 string. */
  checkedAt: string;
  /** 'fixture' only from the fixture server: made-up data, never live. */
  source: 'tomtom' | 'fixture';
  /** The length of the path the offsets are measured along, in meters. */
  lengthMeters: number;
  /** Sorted by where they start. No two overlap. */
  zones: CongestionZone[];
  /** The roads the route follows, sorted by where they start. None overlap. */
  roads: RoadStretch[];
  /**
   * The stretches with traffic too light to be zones, sorted by where they
   * start. None overlaps another or any zone, and no id is used both here and
   * in `zones`. Empty when there are none; never absent.
   */
  minorStretches: MinorStretch[];
}

/**
 * The congestion as POST /route sends it: with how much of the trip's delay
 * is not tied to any zone or minor stretch, read against the traffic level
 * the same answer carries. See attributeDelay.
 */
export interface CongestionAnswer extends RouteCongestion {
  /**
   * The trip's delay, in whole seconds and never below 0, less the delay of
   * every zone and minor stretch. Null when the answer has no traffic level,
   * or one read at another time than the congestion.
   */
  unmarkedDelaySeconds: number | null;
  /**
   * The level the trip would have from `unmarkedDelaySeconds` alone, by the
   * thresholds of traffic.ts. Never worse than the answer's traffic level.
   * Null exactly when `unmarkedDelaySeconds` is.
   */
  unmarkedLevel: TrafficLevel | null;
}

/**
 * A stretch with traffic too light to be a zone by itself, as it was read and
 * before it is joined to its neighbours: what resolveCongestion works from.
 * Its delay is null when none was reported.
 */
export interface LighterStretch extends MinorStretch {
  /** True when the traffic service graded it minor (magnitude 1). */
  gradedMinor: boolean;
}

/**
 * A stretch of a path a traffic service reported traffic on, by the indexes
 * of the path's points where it starts and ends.
 */
export interface TrafficSection {
  /** The index of the path's point where the stretch starts. */
  startPointIndex: number;
  /** The index of the path's point where the stretch ends. */
  endPointIndex: number;
  /** JAM, ROAD_WORK, ROAD_CLOSURE or OTHER, as TomTom names them. */
  simpleCategory?: string;
  /** TomTom's grade: 0 unknown, 1 minor, 2 moderate, 3 major, 4 undefined. */
  magnitudeOfDelay?: number;
  /** Extra travel time over the stretch, in seconds, when reported. */
  delaySeconds?: number;
  /** The service's id for the event behind the traffic, when it gives one. */
  eventId?: string;
}

/**
 * A stretch of a path along one road, by the indexes of the path's points
 * where it starts and ends, with what the service calls the road.
 */
export interface RoadSection {
  /** The index of the path's point where the stretch starts. */
  startPointIndex: number;
  /** The index of the path's point where the stretch ends. */
  endPointIndex: number;
  /** The lower, the more important the road is to the route. */
  importance: number;
  /** The road's numbers, such as "I-80". The first one is the one shown. */
  roadNumbers: string[];
  /** The road's street name, used when it has no number. */
  streetName?: string;
}

/** Everything a traffic service said about the stretches of one path. */
export interface RouteSections {
  /** The stretches with traffic. Empty when the service reported none. */
  traffic: TrafficSection[];
  /** The stretches along the route's main roads. */
  roads: RoadSection[];
}

/** Two points closer than this give no direction of travel. */
export const MIN_DIRECTION_METERS = 30;

/**
 * Zones of the same severity this close together are reported as one, and
 * so are stretches too light to be zones, before their delays are added up.
 */
export const MERGE_GAP_METERS = 150;

/** A zone or a stretch of road shorter than this is not reported. */
export const MIN_STRETCH_METERS = 1;

/**
 * The least delay, in seconds, that makes a stretch the service did not
 * grade minor a minor stretch. Anything less reads as "0 min" wherever a
 * delay is put into words.
 */
export const MIN_MINOR_DELAY_SECONDS = 30;

/** A part of a path, by its offsets in meters. */
interface Span {
  /** Where it starts, in meters along the path from its first point. */
  startMeters: number;
  /** Where it ends, in meters along the path from its first point. */
  endMeters: number;
}

const lengthOf = (span: Span): number => span.endMeters - span.startMeters;

/**
 * Distance in meters from a path's first point to each of its points. This
 * is the measure every offset in this module is on. Empty for an empty path.
 */
export function pathOffsets(points: GeoPoint[]): number[] {
  return points.length === 0
    ? []
    : cumulativeDistances(points.map(projectorAround(points[0])));
}

/**
 * The place on a path a given distance from its first point, between the two
 * points on either side. `offsets` are the path's own, from `pathOffsets`. A
 * distance before the start or past the end gives that end of the path.
 */
export function pointAtOffset(
  points: GeoPoint[],
  offsets: number[],
  meters: number,
): GeoPoint {
  const last = points.length - 1;
  if (!(meters > 0) || last <= 0) {
    return points[0];
  }
  let i = 1;
  while (i < last && offsets[i] < meters) {
    i += 1;
  }
  const before = points[i - 1];
  const after = points[i];
  const span = offsets[i] - offsets[i - 1];
  const share = span > 0 ? Math.min(1, (meters - offsets[i - 1]) / span) : 1;
  return {
    lat: before.lat + (after.lat - before.lat) * share,
    lng: before.lng + (after.lng - before.lng) * share,
  };
}

/**
 * How severe a reported stretch of traffic is, or null when it is too light
 * to be a zone. Heavy: the service grades the delay major (3) or undefined
 * (4, which is how it grades closures and other open-ended delays), the road
 * is closed, or the delay is at least HEAVY_DELAY_MINUTES. Moderate: it
 * grades the delay moderate (2), or the delay is at least
 * MODERATE_DELAY_MINUTES. The delay thresholds are the whole-route ones of
 * traffic.ts, compared in whole seconds as they are there.
 */
export function congestionSeverity(section: {
  magnitudeOfDelay?: number;
  simpleCategory?: string;
  delaySeconds?: number | null;
}): CongestionSeverity | null {
  const { magnitudeOfDelay, simpleCategory, delaySeconds } = section;
  const delay =
    typeof delaySeconds === 'number' && Number.isFinite(delaySeconds)
      ? Math.round(delaySeconds)
      : 0;
  if (
    magnitudeOfDelay === 3 ||
    magnitudeOfDelay === 4 ||
    simpleCategory === 'ROAD_CLOSURE' ||
    delay >= HEAVY_DELAY_MINUTES * 60
  ) {
    return 'heavy';
  }
  if (magnitudeOfDelay === 2 || delay >= MODERATE_DELAY_MINUTES * 60) {
    return 'moderate';
  }
  return null;
}

/** What is slowing a stretch down, from the service's category for it. */
export function congestionKind(simpleCategory?: string): CongestionKind {
  switch (simpleCategory) {
    case 'JAM':
      return 'jam';
    case 'ROAD_WORK':
      return 'road_work';
    case 'ROAD_CLOSURE':
      return 'closure';
    default:
      return 'other';
  }
}

const QUARTERS: CompassDirection[] = ['north', 'east', 'south', 'west'];

/**
 * The direction of travel from one point to another, to the nearest quarter
 * of the compass. Null when they are closer than MIN_DIRECTION_METERS, which
 * is too short a line to read a direction from.
 */
export function compassDirection(
  from: GeoPoint,
  to: GeoPoint,
): CompassDirection | null {
  // Written so that a distance that is not a number gives null too.
  if (!(distanceMeters(from, to) >= MIN_DIRECTION_METERS)) {
    return null;
  }
  return QUARTERS[Math.round(bearingDegrees(from, to) / 90) % 4];
}

/**
 * A numbered road: letters, then a number, as in I-80, US-50, CA-99 and
 * SR-51, or a word for the kind of road, then a number, as in Business 80.
 */
const ROAD_NUMBER =
  /^(?:[A-Z]{1,3}[- ]?\d{1,4}[A-Z]?(?: (?:Business|Bus|Alt|Byp|Spur|Loop|Truck))?|(?:Business|Interstate|Highway|Hwy|Route|State Route|State Highway|County Road) \d{1,4}[A-Z]?)$/;

/** A road label that ends in a direction, as in "I-80 E" or "I-80 East". */
const SIGNED = /^(.*\S)\s+(N|E|S|W|North|East|South|West)$/;

const SIGNED_DIRECTION: Record<string, CompassDirection> = {
  N: 'north',
  E: 'east',
  S: 'south',
  W: 'west',
};

/** True for a name that is a road number, such as "US-50" or "Business 80". */
export function isRoadNumber(text: string): boolean {
  return ROAD_NUMBER.test(text.trim().replace(/\s+/g, ' '));
}

/** A road's name, taken apart for display. */
export interface RoadName {
  /** The name without any direction, such as "I-80" or "J Street". */
  base: string;
  /** True for a numbered road, which is shown with a direction of travel. */
  numbered: boolean;
  /** The direction the service's own label ended in ("I-80 E"), if any. */
  signed: CompassDirection | null;
}

const tidy = (text: unknown): string =>
  typeof text === 'string' ? text.trim().replace(/\s+/g, ' ') : '';

/**
 * The name to show for a road: its first road number, or else its street
 * name. Null when it has neither. A numbered road whose label already ends
 * in a direction ("I-80 E") gives that direction up to `signed`, so it is
 * written out once rather than doubled. A street keeps its name whole:
 * "Avenue E" is a street, not Avenue heading east.
 */
export function roadName(
  roadNumbers: readonly string[] = [],
  streetName?: string,
): RoadName | null {
  const text = roadNumbers.map(tidy).find(Boolean) ?? tidy(streetName);
  if (!text) {
    return null;
  }
  const signed = SIGNED.exec(text);
  if (signed && ROAD_NUMBER.test(signed[1])) {
    return {
      base: signed[1],
      numbered: true,
      signed: SIGNED_DIRECTION[signed[2][0]],
    };
  }
  return { base: text, numbered: ROAD_NUMBER.test(text), signed: null };
}

/**
 * A road's display name. A numbered road gets a direction as a capitalised
 * word, "US-50 East": the one its own label carried when it had one, since
 * that is what the road's signs say, and otherwise the direction of travel
 * given here. With neither it is the bare number. A street never gets one:
 * "J Street".
 */
export function displayRoadName(
  name: RoadName,
  travel: CompassDirection | null,
): string {
  const direction = name.signed ?? travel;
  if (!name.numbered || direction === null) {
    return name.base;
  }
  return `${name.base} ${direction[0].toUpperCase()}${direction.slice(1)}`;
}

/**
 * A zone's id: the traffic service's own id for the event when it gave one,
 * and otherwise one made from the kind and the offsets to the nearest meter,
 * so the same stretch of the same route gets the same id every time.
 */
export function zoneId(
  kind: CongestionKind,
  startMeters: number,
  endMeters: number,
  eventId?: string,
): string {
  return eventId
    ? eventId
    : `${kind}-${Math.round(startMeters)}-${Math.round(endMeters)}`;
}

/**
 * The part of a path between two of its points, in meters. TomTom does not
 * document whether its point indexes run over every leg of a route joined
 * together; this takes them to index the path as tomtom.ts flattens it, and
 * is careful about the rest: indexes that are not whole numbers, or that run
 * backwards, give null, and indexes off either end are pulled back onto the
 * path. A stretch wholly off the path is pulled back to one point of it, with
 * no length. What the caller does with a stretch it cannot place is its own
 * business: see routeCongestion.
 */
function spanOf(
  section: { startPointIndex: number; endPointIndex: number },
  offsets: number[],
): { span: Span; start: number; end: number } | null {
  const { startPointIndex, endPointIndex } = section;
  if (
    !Number.isInteger(startPointIndex) ||
    !Number.isInteger(endPointIndex) ||
    startPointIndex > endPointIndex
  ) {
    return null;
  }
  const last = offsets.length - 1;
  const start = Math.min(last, Math.max(0, startPointIndex));
  const end = Math.min(last, Math.max(0, endPointIndex));
  return {
    span: { startMeters: offsets[start], endMeters: offsets[end] },
    start,
    end,
  };
}

/** What is left of a span once the given spans are cut out of it, in order. */
function cutOut(span: Span, cuts: Span[]): Span[] {
  let pieces: Span[] = [span];
  for (const cut of cuts) {
    pieces = pieces.flatMap(piece => {
      if (
        cut.endMeters <= piece.startMeters ||
        cut.startMeters >= piece.endMeters
      ) {
        return [piece];
      }
      // What is before the cut and what is after it; either may be nothing.
      return [
        { startMeters: piece.startMeters, endMeters: cut.startMeters },
        { startMeters: cut.endMeters, endMeters: piece.endMeters },
      ].filter(left => lengthOf(left) > 0);
    });
  }
  return pieces.filter(piece => lengthOf(piece) >= MIN_STRETCH_METERS);
}

const byStart = <T extends Span & { id?: string }>(a: T, b: T): number =>
  a.startMeters - b.startMeters ||
  a.endMeters - b.endMeters ||
  (a.id ?? '').localeCompare(b.id ?? '');

/** Two zones of one severity as one zone. `first` is the one starting earlier. */
function joined(first: CongestionZone, second: CongestionZone): CongestionZone {
  // The name and the direction stay together: "US-50 East" heads east.
  const named =
    first.roadName !== null
      ? first
      : second.roadName !== null
      ? second
      : first.direction !== null
      ? first
      : second;
  return {
    id: first.id,
    startMeters: first.startMeters,
    endMeters: Math.max(first.endMeters, second.endMeters),
    severity: first.severity,
    delaySeconds:
      first.delaySeconds === null && second.delaySeconds === null
        ? null
        : (first.delaySeconds ?? 0) + (second.delaySeconds ?? 0),
    roadName: named.roadName,
    direction: named.direction,
    kind:
      first.kind !== second.kind &&
      (first.kind === 'closure' || second.kind === 'closure')
        ? 'closure'
        : first.kind,
  };
}

/**
 * Joins each zone to the one before it when they are of the same severity
 * and overlap, touch, or are no more than MERGE_GAP_METERS apart. Zones must
 * be sorted by where they start.
 */
function joinNeighbours(sorted: CongestionZone[]): CongestionZone[] {
  const out: CongestionZone[] = [];
  for (const zone of sorted) {
    const last = out[out.length - 1];
    if (
      last &&
      last.severity === zone.severity &&
      zone.startMeters - last.endMeters <= MERGE_GAP_METERS
    ) {
      out[out.length - 1] = joined(last, zone);
    } else {
      out.push(zone);
    }
  }
  return out;
}

/** True for a delay that is heavy by itself, whatever else is known. */
const isHeavyDelay = (delaySeconds: number | null): boolean =>
  congestionSeverity({ delaySeconds }) === 'heavy';

/**
 * The zones as they are reported: sorted by where they start, none
 * overlapping, no id used twice.
 *
 * - Zones of the same severity that overlap, touch, or are no more than
 *   MERGE_GAP_METERS apart become one. Their delays add (null when neither
 *   has one), and the first road name is kept, with its direction. The id is
 *   the earlier zone's. A closure joined to anything else is a closure.
 * - Where a heavy zone and a moderate one overlap, the heavy one wins: the
 *   moderate zone is trimmed back to what lies outside it, or split in two
 *   when the heavy one lies inside it. A piece keeps the share of the delay
 *   that its length is of the whole zone's, so the pieces never add up to
 *   more than was reported.
 * - A moderate zone whose delay is, or has added up to, a heavy one
 *   (HEAVY_DELAY_MINUTES or more) is heavy, and is then treated as any other
 *   heavy zone: it joins the heavy zones near it and wins over the moderate
 *   ones it overlaps. So how a jam was cut into stretches does not decide
 *   its grade, and no moderate zone leaves with a heavy delay.
 * - A zone, or a piece of one, shorter than MIN_STRETCH_METERS is dropped.
 * - A second zone with an id already used (the second piece of a split, or
 *   two reports of one event) has "~2" added to it, a third "~3".
 */
export function resolveZones(zones: CongestionZone[]): CongestionZone[] {
  let resolved = zones.filter(zone => lengthOf(zone) >= MIN_STRETCH_METERS);
  // Each round after the first turns at least one moderate zone heavy, and
  // nothing turns a heavy zone back, so this ends.
  for (let settled = false; !settled; ) {
    const heavy = joinNeighbours(
      resolved.filter(zone => zone.severity === 'heavy').sort(byStart),
    );
    const moderate = resolved
      .filter(zone => zone.severity !== 'heavy')
      .flatMap(zone =>
        cutOut(zone, heavy).map(piece => ({
          ...zone,
          ...piece,
          delaySeconds:
            zone.delaySeconds === null
              ? null
              : Math.max(
                  1,
                  Math.round(
                    (zone.delaySeconds * lengthOf(piece)) / lengthOf(zone),
                  ),
                ),
        })),
      );
    // A moderate zone no longer overlaps a heavy one, so in order of start a
    // heavy zone always sorts between the moderate ones on either side of
    // it, and joining neighbours cannot join across it.
    resolved = joinNeighbours([...heavy, ...moderate].sort(byStart));
    settled = true;
    resolved = resolved.map(zone => {
      if (zone.severity === 'heavy' || !isHeavyDelay(zone.delaySeconds)) {
        return zone;
      }
      settled = false;
      return { ...zone, severity: 'heavy' as const };
    });
  }

  const used = new Set<string>();
  return resolved.map(zone => {
    let id = zone.id;
    for (let copy = 2; used.has(id); copy++) {
      id = `${zone.id}~${copy}`;
    }
    used.add(id);
    return id === zone.id ? zone : { ...zone, id };
  });
}

/** A lighter stretch in the shape of a zone, so that it joins as zones do. */
const asZone = (stretch: LighterStretch): CongestionZone => ({
  id: stretch.id,
  startMeters: stretch.startMeters,
  endMeters: stretch.endMeters,
  // A stand-in, so that every lighter stretch joins every other one. It
  // never leaves: a joined stretch is graded again on its delay.
  severity: 'moderate',
  delaySeconds: stretch.delaySeconds,
  roadName: stretch.roadName,
  direction: stretch.direction,
  kind: stretch.kind,
});

/**
 * The minor stretches of a route, from its stretches too light to be zones
 * and the zones as they are reported (from resolveZones). Sorted by where
 * they start, none overlapping another or any zone, no id used twice or used
 * by a zone.
 *
 * - Only a stretch the service graded minor, or one with a delay, can be
 *   part of one. A stretch with neither still carries the join of lighter
 *   stretches into a zone, but says nothing about where the delay is.
 * - Those that overlap, touch, or are no more than MERGE_GAP_METERS apart
 *   are joined as zones are: their delays add (null when none has one), the
 *   first road name is kept with its direction, and the id is the earlier
 *   one's. A joined stretch counts as graded minor when any part of it was.
 * - A joined stretch is kept when it was graded minor, or when its delay
 *   comes to MIN_MINOR_DELAY_SECONDS or more. Otherwise its delay is simply
 *   not placed anywhere.
 * - A zone always wins: what a zone covers is cut out, and each piece left
 *   keeps the share of the delay that its length is of the whole stretch's,
 *   at least a second, as resolveZones shares a moderate zone's. A piece
 *   shorter than MIN_STRETCH_METERS is dropped. Lighter stretches whose
 *   delays add up to a zone's are that zone already (resolveCongestion
 *   joins them over the same gaps and more), so they are cut out whole and
 *   nothing is reported twice.
 * - A piece whose id is already used, by a zone or by an earlier piece, has
 *   "~2" added to it, the next "~3", as resolveZones does.
 */
export function resolveMinorStretches(
  lighter: LighterStretch[],
  zones: CongestionZone[],
): MinorStretch[] {
  const groups: Array<{ stretch: CongestionZone; gradedMinor: boolean }> = [];
  const candidates = lighter
    .filter(stretch => stretch.gradedMinor || stretch.delaySeconds !== null)
    .map(stretch => ({
      stretch: asZone(stretch),
      gradedMinor: stretch.gradedMinor,
    }))
    .sort((a, b) => byStart(a.stretch, b.stretch));
  for (const candidate of candidates) {
    const last = groups[groups.length - 1];
    if (
      last &&
      candidate.stretch.startMeters - last.stretch.endMeters <= MERGE_GAP_METERS
    ) {
      last.stretch = joined(last.stretch, candidate.stretch);
      last.gradedMinor = last.gradedMinor || candidate.gradedMinor;
    } else {
      groups.push({ ...candidate });
    }
  }

  const cuts = [...zones].sort(byStart);
  const used = new Set(zones.map(zone => zone.id));
  const out: MinorStretch[] = [];
  for (const { stretch, gradedMinor } of groups) {
    const { delaySeconds } = stretch;
    if (
      !gradedMinor &&
      !(
        delaySeconds !== null &&
        Math.round(delaySeconds) >= MIN_MINOR_DELAY_SECONDS
      )
    ) {
      continue;
    }
    for (const piece of cutOut(stretch, cuts)) {
      let id = stretch.id;
      for (let copy = 2; used.has(id); copy++) {
        id = `${stretch.id}~${copy}`;
      }
      used.add(id);
      out.push({
        id,
        startMeters: piece.startMeters,
        endMeters: piece.endMeters,
        delaySeconds:
          delaySeconds === null
            ? null
            : Math.max(
                1,
                Math.round(
                  (delaySeconds * lengthOf(piece)) / lengthOf(stretch),
                ),
              ),
        roadName: stretch.roadName,
        direction: stretch.direction,
        kind: stretch.kind,
      });
    }
  }
  return out.sort(byStart);
}

/**
 * The zones and minor stretches of a route, from the stretches the service
 * graded moderate or heavy and the ones too light to be zones by themselves.
 * Live answers and the fixture's both go through here, so the same report
 * leaves the same way from either.
 *
 * Lighter stretches that overlap, touch, or are no more than
 * MERGE_GAP_METERS apart are joined, their delays added, and the joined
 * stretch graded on that sum by the delay thresholds alone, so one slow
 * corridor reported as several minor stretches is still a zone. Lighter
 * stretches join only each other, and every one of them takes part, with a
 * delay or without. The zones are then resolveZones of the graded ones and
 * these, and the minor stretches are resolveMinorStretches of the lighter
 * ones around those zones.
 */
export function resolveCongestion(
  graded: CongestionZone[],
  lighter: LighterStretch[],
): { zones: CongestionZone[]; minorStretches: MinorStretch[] } {
  const added = joinNeighbours(lighter.map(asZone).sort(byStart)).flatMap(
    stretch => {
      const severity = congestionSeverity({
        delaySeconds: stretch.delaySeconds,
      });
      return severity ? [{ ...stretch, severity }] : [];
    },
  );
  const zones = resolveZones([...graded, ...added]);
  return { zones, minorStretches: resolveMinorStretches(lighter, zones) };
}

/** A stretch of road that still knows its name's parts, for naming zones. */
interface NamedStretch extends Span {
  /** The road's name in parts, to be shown with a zone's own direction. */
  road: RoadName;
  /** The road's display name for the stretch as a whole. */
  name: string;
}

/**
 * The stretches of road a route follows, sorted by where they start, none
 * overlapping. Where two overlap the more important one keeps the ground
 * and the other keeps only what is left over. A stretch with no name, or
 * shorter than MIN_STRETCH_METERS, is left out.
 */
function resolveRoads(
  points: GeoPoint[],
  offsets: number[],
  sections: RoadSection[],
): NamedStretch[] {
  const candidates = sections.flatMap((section, order) => {
    const at = spanOf(section, offsets);
    const road = roadName(section.roadNumbers, section.streetName);
    if (!at || !road) {
      return [];
    }
    return [
      {
        span: at.span,
        road,
        name: displayRoadName(
          road,
          compassDirection(points[at.start], points[at.end]),
        ),
        importance: Number.isFinite(section.importance)
          ? section.importance
          : Infinity,
        order,
      },
    ];
  });
  candidates.sort(
    (a, b) =>
      // Infinity minus Infinity is not a number, so compare before subtracting.
      (a.importance === b.importance ? 0 : a.importance - b.importance) ||
      a.span.startMeters - b.span.startMeters ||
      a.order - b.order,
  );
  const taken: NamedStretch[] = [];
  for (const { span, road, name } of candidates) {
    for (const piece of cutOut(span, taken)) {
      taken.push({ ...piece, road, name });
    }
  }
  return taken.sort(byStart);
}

/**
 * The road a zone is on: the one the route is following where the zone
 * starts, which is where a driver meets it, or else the one it shares the
 * most ground with. Undefined when no named road reaches the zone.
 */
function roadOf(zone: Span, roads: NamedStretch[]): NamedStretch | undefined {
  const atStart = roads.find(
    road =>
      road.startMeters <= zone.startMeters && zone.startMeters < road.endMeters,
  );
  if (atStart) {
    return atStart;
  }
  let best: NamedStretch | undefined;
  let bestShared = 0;
  for (const road of roads) {
    const shared =
      Math.min(zone.endMeters, road.endMeters) -
      Math.max(zone.startMeters, road.startMeters);
    if (shared > bestShared) {
      best = road;
      bestShared = shared;
    }
  }
  return best;
}

/** How bad a section is by itself, as a number to compare two reports by. */
const gradeOf = (section: TrafficSection): number => {
  const severity = congestionSeverity(section);
  return severity === 'heavy' ? 2 : severity === 'moderate' ? 1 : 0;
};

/** A section's delay when it reported one above nothing, and otherwise null. */
const delayOf = ({ delaySeconds }: TrafficSection): number | null =>
  typeof delaySeconds === 'number' &&
  Number.isFinite(delaySeconds) &&
  delaySeconds > 0
    ? delaySeconds
    : null;

/**
 * The sections with a second report of the same event over the same points
 * left out, so its delay is counted once when delays are added up. Of two
 * such reports that differ, the worse one is kept: the heavier grade, then
 * the longer delay. Sections without an event id are all kept. Exported
 * so the check-trip diagnostic adds up section delays the same way.
 */
export function withoutRepeats(sections: TrafficSection[]): TrafficSection[] {
  const kept = new Map<string, TrafficSection>();
  sections.forEach((section, order) => {
    const key = section.eventId
      ? `${section.eventId} ${section.startPointIndex} ${section.endPointIndex}`
      : `#${order}`;
    const seen = kept.get(key);
    if (
      !seen ||
      gradeOf(section) > gradeOf(seen) ||
      (gradeOf(section) === gradeOf(seen) &&
        (delayOf(section) ?? 0) > (delayOf(seen) ?? 0))
    ) {
      kept.set(key, section);
    }
  });
  return [...kept.values()];
}

/**
 * The congestion on a path, from what the traffic service said about its
 * stretches. Offsets are along the path given here, in full.
 *
 * Null (unknown) when the service said nothing about stretches at all
 * (`sections` is absent), when the path has no length to measure along, or
 * when the time it was read is not a time. With `sections` present and no
 * traffic in it, the answer has empty `zones` and `minorStretches`:
 * confirmed clear.
 *
 * Null as well when the service graded a stretch moderate or heavy and it
 * cannot be put on the path: its indexes are not whole numbers, run
 * backwards, lie wholly off the path, or leave it shorter than
 * MIN_STRETCH_METERS. That is traffic somewhere unknown, and leaving it out
 * would send the route as confirmed clear. A stretch only partly off the
 * path is pulled back onto it and kept.
 *
 * A stretch too light to be a zone by itself is not dropped at once: see
 * resolveCongestion, which turns lighter stretches that add up into zones
 * and reports what is left of them as minor stretches. One that is graded
 * minor (magnitude 1) counts as graded minor there. A lighter stretch that
 * cannot be placed is left out, and its delay with it, so it is part of the
 * delay attributeDelay finds tied to no stretch.
 *
 * A zone's road is the one `roadOf` gives. Its direction is the way the path
 * runs over the ground the zone covers on that road, so a zone that starts
 * on one road and runs on onto the next is not given the next road's
 * direction; with no named road it is the way the path runs from the zone's
 * first point to its last. Its road is named by `displayRoadName` with that
 * direction.
 */
export function routeCongestion(
  points: GeoPoint[],
  sections: RouteSections | null | undefined,
  checkedAt: Date,
  source: RouteCongestion['source'],
): RouteCongestion | null {
  if (!sections || points.length < 2 || Number.isNaN(checkedAt.getTime())) {
    return null;
  }
  const offsets = pathOffsets(points);
  const lengthMeters = offsets[offsets.length - 1];
  if (!(lengthMeters > 0) || !Number.isFinite(lengthMeters)) {
    return null;
  }
  const roads = resolveRoads(points, offsets, sections.roads);
  const graded: CongestionZone[] = [];
  const lighter: LighterStretch[] = [];
  for (const section of withoutRepeats(sections.traffic)) {
    const severity = congestionSeverity(section);
    const at = spanOf(section, offsets);
    if (!at || lengthOf(at.span) < MIN_STRETCH_METERS) {
      if (severity) {
        return null;
      }
      continue;
    }
    const { startMeters, endMeters } = at.span;
    const kind = congestionKind(section.simpleCategory);
    const road = roadOf(at.span, roads);
    const direction = road
      ? compassDirection(
          pointAtOffset(
            points,
            offsets,
            Math.max(startMeters, road.startMeters),
          ),
          pointAtOffset(points, offsets, Math.min(endMeters, road.endMeters)),
        )
      : compassDirection(points[at.start], points[at.end]);
    const id = zoneId(kind, startMeters, endMeters, section.eventId);
    // A delay of nothing says no more than no delay at all.
    const delaySeconds = delayOf(section);
    const roadLabel = road ? displayRoadName(road.road, direction) : null;
    if (severity) {
      graded.push({
        id,
        startMeters,
        endMeters,
        severity,
        delaySeconds,
        roadName: roadLabel,
        direction,
        kind,
      });
    } else {
      lighter.push({
        id,
        startMeters,
        endMeters,
        delaySeconds,
        roadName: roadLabel,
        direction,
        kind,
        gradedMinor: section.magnitudeOfDelay === 1,
      });
    }
  }
  const { zones, minorStretches } = resolveCongestion(graded, lighter);
  return {
    checkedAt: checkedAt.toISOString(),
    source,
    lengthMeters,
    zones,
    roads: roads.map(({ startMeters, endMeters, name }) => ({
      startMeters,
      endMeters,
      name,
    })),
    minorStretches,
  };
}

/**
 * The same congestion measured along a thinned copy of its path, which is
 * what a client is sent and draws. `points` is the full path the congestion
 * was measured on and `keptIndexes` the indexes of the points that are kept,
 * in order, the first and last among them.
 *
 * Each offset is carried over piece by piece: it lies between two kept
 * points on the full path, and lands the same share of the way between them
 * on the thinned one. So a zone starts and ends where it did on the ground,
 * and `lengthMeters` is the length of the thinned points on the same
 * projection. With every point kept nothing moves.
 *
 * Only the fields of the wire contract are copied, whatever else a provider
 * attached. A stretch of road or a minor stretch that thinning leaves
 * shorter than MIN_STRETCH_METERS is dropped; a dropped minor stretch's delay
 * then counts as tied to no stretch (see attributeDelay), which is what it
 * is on the path sent. Null when the thinned path has no length,
 * or when an index is not one of the path's. Null as well when thinning
 * leaves a zone shorter than MIN_STRETCH_METERS: without it the answer would
 * say the route is clear where a zone was reported.
 */
export function remeasureCongestion(
  congestion: RouteCongestion,
  points: GeoPoint[],
  keptIndexes: number[],
): RouteCongestion | null {
  if (
    points.length < 2 ||
    keptIndexes.length < 2 ||
    keptIndexes.some(i => !Number.isInteger(i) || i < 0 || i >= points.length)
  ) {
    return null;
  }
  const projected = points.map(projectorAround(points[0]));
  const full = cumulativeDistances(projected);
  const fullAtKept = keptIndexes.map(i => full[i]);
  const thinned = cumulativeDistances(keptIndexes.map(i => projected[i]));
  const last = thinned.length - 1;
  const lengthMeters = thinned[last];
  if (!(lengthMeters > 0) || !Number.isFinite(lengthMeters)) {
    return null;
  }

  const carried = (meters: number): number => {
    if (!(meters > fullAtKept[0])) {
      return 0;
    }
    if (meters >= fullAtKept[last]) {
      return lengthMeters;
    }
    // The last kept point at or before the offset.
    let low = 0;
    let high = last - 1;
    while (low < high) {
      const middle = Math.ceil((low + high) / 2);
      if (fullAtKept[middle] <= meters) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    const span = fullAtKept[low + 1] - fullAtKept[low];
    // Two kept points at the same place on the full path have nothing between.
    const share = span > 0 ? (meters - fullAtKept[low]) / span : 0;
    return Math.min(
      lengthMeters,
      thinned[low] + share * (thinned[low + 1] - thinned[low]),
    );
  };
  const moved = <T extends Span>(stretch: T): Span => ({
    startMeters: carried(stretch.startMeters),
    endMeters: carried(stretch.endMeters),
  });
  const kept = (span: Span): boolean => lengthOf(span) >= MIN_STRETCH_METERS;

  const zones: CongestionZone[] = [];
  for (const zone of congestion.zones) {
    const span = moved(zone);
    if (!kept(span)) {
      return null;
    }
    zones.push({
      id: zone.id,
      startMeters: span.startMeters,
      endMeters: span.endMeters,
      severity: zone.severity,
      delaySeconds: zone.delaySeconds,
      roadName: zone.roadName,
      direction: zone.direction,
      kind: zone.kind,
    });
  }
  return {
    checkedAt: congestion.checkedAt,
    source: congestion.source,
    lengthMeters,
    zones,
    roads: congestion.roads.flatMap(road => {
      const span = moved(road);
      return kept(span)
        ? [
            {
              startMeters: span.startMeters,
              endMeters: span.endMeters,
              name: road.name,
            },
          ]
        : [];
    }),
    minorStretches: congestion.minorStretches.flatMap(stretch => {
      const span = moved(stretch);
      return kept(span)
        ? [
            {
              id: stretch.id,
              startMeters: span.startMeters,
              endMeters: span.endMeters,
              delaySeconds: stretch.delaySeconds,
              roadName: stretch.roadName,
              direction: stretch.direction,
              kind: stretch.kind,
            },
          ]
        : [];
    }),
  };
}

/**
 * The congestion with how much of the trip's delay no zone or minor stretch
 * accounts for, read against `traffic`, the level the same answer carries.
 *
 * The trip's delay is the live drive time less the no-traffic time, in whole
 * seconds as trafficLevel compares them. The delay placed is the sum of the
 * delays of every zone and minor stretch, a stretch without one counting as
 * none. What is left, `unmarkedDelaySeconds`, is the difference rounded to
 * a whole second, and 0 when more was placed than the trip's delay. Its
 * level, `unmarkedLevel`, is trafficLevel of the no-traffic time with only
 * that delay on top, so it is never worse than `traffic.level`: the
 * thresholds only get easier to miss as the delay shrinks. The thresholds
 * are the whole trip's, so a leftover delay graded light can still be just
 * under MODERATE_DELAY_MINUTES, or just under a fifth of the no-traffic time
 * when that is more (on a 24-minute drive, some 4.8 minutes): the same
 * allowance that lets a whole trip be called light.
 *
 * Both are null when there is no traffic level, or when it was read at
 * another time than the congestion: two readings cannot be set against each
 * other. Call it on the congestion as it is sent, after remeasureCongestion,
 * so that a stretch thinning dropped counts as not placed.
 */
export function attributeDelay(
  congestion: RouteCongestion,
  traffic: TrafficReading | null,
): CongestionAnswer {
  if (!traffic || traffic.checkedAt !== congestion.checkedAt) {
    return { ...congestion, unmarkedDelaySeconds: null, unmarkedLevel: null };
  }
  const free = Math.round(traffic.freeFlowMinutes * 60);
  const trip = Math.round(traffic.liveMinutes * 60) - free;
  const placed = [...congestion.zones, ...congestion.minorStretches].reduce(
    (sum, stretch) => sum + (stretch.delaySeconds ?? 0),
    0,
  );
  const unmarked = Math.max(0, Math.round(trip - placed));
  return {
    ...congestion,
    unmarkedDelaySeconds: unmarked,
    unmarkedLevel: trafficLevel((free + unmarked) / 60, free / 60),
  };
}
