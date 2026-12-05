/**
 * Turn-by-turn directions for a route: the wire shape of the `guidance`
 * member of POST /route, the rules that turn a routing service's
 * instructions into it, and the remeasuring that moves them onto the thinned
 * points the client is sent.
 *
 * Directions come only from the router that drew the path. Nothing here
 * invents a turn from the line's shape, and a maneuver it cannot read fails
 * the whole list (null) rather than leaving one turn silently out.
 *
 * Every offset is in meters along a path from its first point, on the flat
 * projection of util/geo.ts around that first point: the measure congestion
 * offsets are on (see pathOffsets in congestion.ts).
 */

import { GeoPoint, projectorAround } from '../util/geo';
import { pathOffsets } from './congestion';
import { cumulativeDistances } from './providers/routing/routeMatch';

/** What the driver does at a step. */
export type GuidanceManeuver =
  | 'depart'
  | 'straight'
  | 'slight_left'
  | 'slight_right'
  | 'turn_left'
  | 'turn_right'
  | 'sharp_left'
  | 'sharp_right'
  | 'keep_left'
  | 'keep_right'
  | 'u_turn'
  | 'roundabout'
  | 'merge'
  | 'ramp_left'
  | 'ramp_right'
  | 'arrive';

/** Every maneuver the wire may carry. */
export const GUIDANCE_MANEUVERS: readonly GuidanceManeuver[] = [
  'depart',
  'straight',
  'slight_left',
  'slight_right',
  'turn_left',
  'turn_right',
  'sharp_left',
  'sharp_right',
  'keep_left',
  'keep_right',
  'u_turn',
  'roundabout',
  'merge',
  'ramp_left',
  'ramp_right',
  'arrive',
];

/** One maneuver along the route. */
export interface GuidanceStep {
  /** Where the maneuver happens, in meters along the path, 0..lengthMeters. */
  atMeters: number;
  maneuver: GuidanceManeuver;
  /** The display name of the road taken from that point. Null when unknown. */
  road: string | null;
}

/**
 * The directions a routing service gave for a route. Null in its place means
 * the router gave none. Independent of traffic: a fallback route may still
 * carry the directions of the router that drew it.
 */
export interface RouteGuidance {
  /** Who wrote the directions. 'fixture' is made-up test data. */
  source: 'tomtom' | 'osrm' | 'fixture';
  /** The length of the path the offsets are measured along, in meters. */
  lengthMeters: number;
  /** Sorted by `atMeters`. */
  steps: GuidanceStep[];
}

/** Not a maneuver for the driver: the step is left out, the rest stand. */
export const SKIP_STEP = 'skip';

const finite = (value: unknown): number | undefined =>
  typeof value === 'number' && Number.isFinite(value) ? value : undefined;

/** The first of these that is a non-blank string, trimmed; else null. */
export function roadLabel(...candidates: unknown[]): string | null {
  for (const candidate of candidates) {
    if (typeof candidate === 'string' && candidate.trim()) {
      return candidate.trim();
    }
  }
  return null;
}

/**
 * A TomTom maneuver code (instructionsType=coded) as a wire maneuver,
 * SKIP_STEP for a waypoint, or undefined for a code not known here.
 * `turnAngle` is TomTom's turnAngleInDecimalDegrees, negative to the left
 * (TomTom: -179 to -1 is a left turn, 1 to 179 a right turn); it decides
 * which side an entrance ramp or exit is on when the code does not say.
 * Without a turn to either side, `drivingSide` (the side traffic keeps to
 * there, "LEFT" or "RIGHT") puts the ramp on that side; without either the
 * ramp is on the right.
 */
export function tomTomManeuver(
  code: string,
  turnAngle?: number,
  drivingSide?: string,
): GuidanceManeuver | typeof SKIP_STEP | undefined {
  if (code.startsWith('WAYPOINT_')) {
    return SKIP_STEP;
  }
  if (code === 'ARRIVE' || code.startsWith('ARRIVE_')) {
    return 'arrive';
  }
  switch (code) {
    case 'DEPART':
      return 'depart';
    case 'STRAIGHT':
    case 'FOLLOW':
    case 'SWITCH_PARALLEL_ROAD':
    case 'SWITCH_MAIN_ROAD':
      return 'straight';
    case 'BEAR_LEFT':
      return 'slight_left';
    case 'BEAR_RIGHT':
      return 'slight_right';
    case 'KEEP_LEFT':
      return 'keep_left';
    case 'KEEP_RIGHT':
      return 'keep_right';
    case 'TURN_LEFT':
      return 'turn_left';
    case 'TURN_RIGHT':
      return 'turn_right';
    case 'SHARP_LEFT':
      return 'sharp_left';
    case 'SHARP_RIGHT':
      return 'sharp_right';
    case 'MAKE_UTURN':
    case 'TRY_MAKE_UTURN':
      return 'u_turn';
    case 'ROUNDABOUT_CROSS':
    case 'ROUNDABOUT_LEFT':
    case 'ROUNDABOUT_RIGHT':
    case 'ROUNDABOUT_BACK':
      return 'roundabout';
    case 'ENTER_MOTORWAY':
    case 'ENTER_FREEWAY':
    case 'ENTER_HIGHWAY':
      return 'merge';
    case 'ENTRANCE_RAMP':
    case 'TAKE_EXIT':
      if (turnAngle !== undefined && turnAngle !== 0) {
        return turnAngle < 0 ? 'ramp_left' : 'ramp_right';
      }
      return drivingSide?.trim().toUpperCase() === 'LEFT'
        ? 'ramp_left'
        : 'ramp_right';
    case 'MOTORWAY_EXIT_LEFT':
      return 'ramp_left';
    case 'MOTORWAY_EXIT_RIGHT':
      return 'ramp_right';
    default:
      return undefined;
  }
}

/**
 * A ramp or fork maneuver on the side an OSRM modifier names: left or right
 * (slight and sharp too), straight for straight ahead, and undefined for a
 * missing or other modifier, so no side is made up.
 */
function osrmSided(
  side: string,
  left: GuidanceManeuver,
  right: GuidanceManeuver,
): GuidanceManeuver | undefined {
  switch (side) {
    case 'left':
    case 'slight left':
    case 'sharp left':
      return left;
    case 'right':
    case 'slight right':
    case 'sharp right':
      return right;
    case 'straight':
      return 'straight';
    default:
      return undefined;
  }
}

/**
 * An OSRM step's maneuver type and modifier as a wire maneuver, or undefined
 * when it cannot be told (an unknown type, or a turn, ramp, or fork without
 * a direction).
 */
export function osrmManeuver(
  type: string,
  modifier?: string,
): GuidanceManeuver | undefined {
  const side = modifier ?? '';
  switch (type) {
    case 'depart':
      return 'depart';
    case 'arrive':
      return 'arrive';
    case 'turn':
    case 'end of road':
    case 'continue':
      // OSRM: continue is a turn in the modifier's direction to stay on the
      // same road, so it is read as one; without a direction it is straight.
      if (type === 'continue' && side === '') {
        return 'straight';
      }
      switch (side) {
        case 'left':
          return 'turn_left';
        case 'right':
          return 'turn_right';
        case 'slight left':
          return 'slight_left';
        case 'slight right':
          return 'slight_right';
        case 'sharp left':
          return 'sharp_left';
        case 'sharp right':
          return 'sharp_right';
        case 'uturn':
          return 'u_turn';
        case 'straight':
          return 'straight';
        default:
          return undefined;
      }
    case 'new name':
    case 'notification':
    case 'use lane':
      // Staying on the road; a U-turn is still a U-turn.
      return side === 'uturn' ? 'u_turn' : 'straight';
    case 'merge':
      return 'merge';
    case 'on ramp':
    case 'off ramp':
    case 'ramp':
      // A ramp straight ahead is read as straight, not merge: an off ramp
      // that runs straight on joins no traffic, and calling it a merge would
      // say more than OSRM did. A side comes only from a modifier that names
      // one; anything else cannot be told.
      return osrmSided(side, 'ramp_left', 'ramp_right');
    case 'fork':
      return osrmSided(side, 'keep_left', 'keep_right');
    case 'roundabout':
    case 'rotary':
    case 'roundabout turn':
    case 'exit roundabout':
    case 'exit rotary':
      return 'roundabout';
    default:
      return undefined;
  }
}

/**
 * Guidance on a path from steps measured along it: each offset clamped into
 * the path, sorted by offset (steps at the same place keep their order).
 * Null when the path has no length or an offset is not a number.
 */
export function guidanceOn(
  points: GeoPoint[],
  source: RouteGuidance['source'],
  steps: GuidanceStep[],
): RouteGuidance | null {
  if (points.length < 2) {
    return null;
  }
  const offsets = pathOffsets(points);
  const lengthMeters = offsets[offsets.length - 1];
  if (!(lengthMeters > 0) || !Number.isFinite(lengthMeters)) {
    return null;
  }
  if (steps.some(step => finite(step.atMeters) === undefined)) {
    return null;
  }
  return {
    source,
    lengthMeters,
    steps: steps
      .map(({ atMeters, maneuver, road }) => ({
        atMeters: Math.min(lengthMeters, Math.max(0, atMeters)),
        maneuver,
        road,
      }))
      .sort((a, b) => a.atMeters - b.atMeters),
  };
}

/**
 * Turns offsets along a full path into offsets along a thinned copy of it,
 * the same way remeasureCongestion does: an offset lies between two kept
 * points on the full path and lands the same share of the way between them
 * on the thinned one. Null when the thinned path has no length or an index
 * is not one of the path's.
 */
export function offsetCarrier(
  points: GeoPoint[],
  keptIndexes: number[],
): { lengthMeters: number; carry(meters: number): number } | null {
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
  const carry = (meters: number): number => {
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
    const share = span > 0 ? (meters - fullAtKept[low]) / span : 0;
    return Math.min(
      lengthMeters,
      thinned[low] + share * (thinned[low + 1] - thinned[low]),
    );
  };
  return { lengthMeters, carry };
}

/**
 * The same guidance measured along a thinned copy of its path, which is what
 * a client is sent and draws. `points` is the full path the guidance was
 * measured on and `keptIndexes` the indexes kept, in order, the first and
 * last among them: the ones congestion is remeasured through. A step at a
 * kept point lands exactly on it. Only the wire fields are copied. Null when
 * the thinned path has no length, an index is not the path's, or a step's
 * offset is not a number.
 */
export function remeasureGuidance(
  guidance: RouteGuidance,
  points: GeoPoint[],
  keptIndexes: number[],
): RouteGuidance | null {
  const carrier = offsetCarrier(points, keptIndexes);
  if (!carrier) {
    return null;
  }
  const { lengthMeters, carry } = carrier;
  const steps: GuidanceStep[] = [];
  for (const step of guidance.steps) {
    const at = finite(step.atMeters);
    if (at === undefined) {
      return null;
    }
    steps.push({
      atMeters: Math.min(lengthMeters, Math.max(0, carry(at))),
      maneuver: step.maneuver,
      road: step.road,
    });
  }
  return {
    source: guidance.source,
    lengthMeters,
    steps: steps.sort((a, b) => a.atMeters - b.atMeters),
  };
}
