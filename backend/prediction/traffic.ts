/**
 * How congested the road is right now, as a level a client can show. Read
 * from a live route: the drive time with traffic now against the drive time
 * with no traffic at all. Nothing here forecasts; it only grades what the
 * live source reported.
 */

export type TrafficLevel = 'light' | 'moderate' | 'heavy';

export interface TrafficReading {
  level: TrafficLevel;
  /** Drive time with traffic right now, in minutes. */
  liveMinutes: number;
  /** Drive time with no traffic, in minutes. */
  freeFlowMinutes: number;
  /** When the live figure was read, as an ISO-8601 string. */
  checkedAt: string;
  /** 'fixture' only from the fixture server: made-up data, never live. */
  source: 'tomtom' | 'fixture';
}

/** Heavy: at least this many times the no-traffic time... */
export const HEAVY_RATIO = 1.5;
/** ...and at least this many minutes slower than it. */
export const HEAVY_DELAY_MINUTES = 10;
/** Moderate: at least this many times the no-traffic time... */
export const MODERATE_RATIO = 1.2;
/** ...and at least this many minutes slower than it. */
export const MODERATE_DELAY_MINUTES = 4;

/**
 * The level for a live drive time against the no-traffic time. Both the
 * ratio and the delay must clear a threshold, so a short trip is not called
 * heavy for a couple of minutes and a long one not for a small share.
 */
export function trafficLevel(
  liveMinutes: number,
  freeFlowMinutes: number,
): TrafficLevel {
  // TomTom reports whole seconds; minutes are those seconds / 60, which can
  // land a hair below a threshold in floating point (240 s -> 3.9999...).
  // Compare in whole seconds, and the ratio by cross-multiplication, so a
  // drive exactly on a threshold gets the higher level.
  const live = Math.round(liveMinutes * 60);
  const free = Math.round(freeFlowMinutes * 60);
  const atLeast = (ratio: number, delayMinutes: number) =>
    live * 100 >= Math.round(ratio * 100) * free &&
    live - free >= delayMinutes * 60;
  if (atLeast(HEAVY_RATIO, HEAVY_DELAY_MINUTES)) {
    return 'heavy';
  }
  if (atLeast(MODERATE_RATIO, MODERATE_DELAY_MINUTES)) {
    return 'moderate';
  }
  return 'light';
}

const usable = (minutes: number): boolean =>
  Number.isFinite(minutes) && minutes > 0;

/**
 * A reading for the wire, or null when either time is missing, not finite
 * or not positive: then there is no level to show.
 */
export function trafficReading(
  liveMinutes: number,
  freeFlowMinutes: number,
  checkedAt: Date,
  source: TrafficReading['source'],
): TrafficReading | null {
  if (
    !usable(liveMinutes) ||
    !usable(freeFlowMinutes) ||
    Number.isNaN(checkedAt.getTime())
  ) {
    return null;
  }
  return {
    level: trafficLevel(liveMinutes, freeFlowMinutes),
    liveMinutes,
    freeFlowMinutes,
    checkedAt: checkedAt.toISOString(),
    source,
  };
}
