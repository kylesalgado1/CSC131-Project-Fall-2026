import { LatLng, Verdict } from '../api/types';
import { startsLater } from './verdictView';

/** How long before the departure time the reminder goes off. */
export const REMINDER_LEAD_MINUTES = 10;

const MINUTE = 60_000;
const EARTH_RADIUS_MILES = 3958.8;

/** Whole minutes until a time, rounded up so "0 min" never shows early. */
export function minutesUntil(at: string | Date, now: Date): number {
  return Math.ceil((new Date(at).getTime() - now.getTime()) / MINUTE);
}

/**
 * What the answer leaves the user to spend: a wait for a set departure, or a
 * window of time for "no need to leave yet". Nothing for the other answers.
 */
export function planKind(verdict: Verdict): 'wait' | 'window' | undefined {
  switch (verdict.action) {
    case 'wait':
    case 'leave_later':
      return 'wait';
    // The user cannot leave until later: there is a wait until then.
    case 'leave_now':
      return startsLater(verdict) ? 'wait' : undefined;
    case 'no_rush':
      return 'window';
    default:
      return undefined;
  }
}

/**
 * When to remind: a few minutes before the departure, or in a few seconds if
 * that moment has passed. Undefined once the departure itself has passed.
 */
export function reminderTime(
  departAt: string | Date,
  now: Date,
  leadMinutes = REMINDER_LEAD_MINUTES,
): Date | undefined {
  const depart = new Date(departAt).getTime();
  if (depart <= now.getTime()) {
    return undefined;
  }
  return new Date(
    Math.max(depart - leadMinutes * MINUTE, now.getTime() + 5_000),
  );
}

const radians = (degrees: number) => (degrees * Math.PI) / 180;

/** Straight-line miles between two points. */
export function distanceMiles(a: LatLng, b: LatLng): number {
  const dLat = radians(b.lat - a.lat);
  const dLng = radians(b.lng - a.lng);
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(radians(a.lat)) *
      Math.cos(radians(b.lat)) *
      Math.sin(dLng / 2) ** 2;
  return 2 * EARTH_RADIUS_MILES * Math.asin(Math.sqrt(h));
}

/** "300 ft" up close, "0.4 mi" further out. */
export function formatDistance(miles: number): string {
  if (miles < 0.1) {
    return `${Math.round((miles * 5280) / 50) * 50} ft`;
  }
  return `${miles.toFixed(1)} mi`;
}

export type TravelMode = 'walk' | 'drive';

export interface Travel {
  mode: TravelMode;
  /** Estimated minutes one way. */
  minutes: number;
}

/** Streets are longer than the straight line between two points. */
const DETOUR_FACTOR = 1.3;
const WALK_MINUTES_PER_MILE = 20; // 3 mph
const DRIVE_MINUTES_PER_MILE = 3; // 20 mph in town
/** Getting to the car and parking it. */
const PARKING_MINUTES = 3;
/** A longer walk than this is made by car. */
export const MAX_WALK_MINUTES = 15;
/** Minutes to be back before the departure. */
export const RETURN_BUFFER_MINUTES = 5;

/**
 * Roughly how long it takes to get somewhere a straight-line distance away: on
 * foot when that is short, otherwise by car. No route is looked up.
 */
export function travelTo(miles: number): Travel {
  const street = miles * DETOUR_FACTOR;
  const walk = Math.max(1, Math.ceil(street * WALK_MINUTES_PER_MILE));
  return walk <= MAX_WALK_MINUTES
    ? { mode: 'walk', minutes: walk }
    : {
        mode: 'drive',
        minutes: Math.ceil(street * DRIVE_MINUTES_PER_MILE) + PARKING_MINUTES,
      };
}

/**
 * When the user has to be back to leave: the departure they confirmed, or the
 * recommended one, or with no need to leave yet the latest one that still
 * makes the deadline. Undefined when that is too far off to say.
 */
export function leaveTime(
  verdict: Verdict,
  confirmedAt?: string,
): string | undefined {
  if (confirmedAt) {
    return confirmedAt;
  }
  return verdict.action === 'no_rush'
    ? verdict.deadline?.latestDeparture?.departAt
    : verdict.recommended.departAt;
}

/**
 * Minutes left to spend at a place, after going there and back with a few
 * minutes to spare. `available` is the minutes until the departure.
 */
export function timeThere(available: number, travel: Travel): number {
  return available - 2 * travel.minutes - RETURN_BUFFER_MINUTES;
}

/** A link that opens directions in the phone's maps app. */
export function mapsUrl(
  place: LatLng & { name: string },
  os: 'ios' | 'android' | string,
  mode: TravelMode = 'walk',
): string {
  const name = encodeURIComponent(place.name);
  const flag = mode === 'walk' ? 'w' : 'd';
  return os === 'ios'
    ? `http://maps.apple.com/?daddr=${place.lat},${place.lng}&dirflg=${flag}&q=${name}`
    : `geo:${place.lat},${place.lng}?q=${place.lat},${place.lng}(${name})`;
}

/** How many places to suggest. */
export const SPOTS_SHOWN = 3;

/**
 * The closest few of a list sorted nearest first, optionally of one kind.
 * Without a kind, the closest of each kind comes before a second of any, so
 * the suggestions are not all alike. The result stays nearest first.
 */
export function closest<T extends { category: string; id: string | number }>(
  spots: T[],
  category?: string,
  count = SPOTS_SHOWN,
): T[] {
  const seen = new Set<T['id']>();
  const matching = spots.filter(spot => {
    if (
      (category !== undefined && spot.category !== category) ||
      seen.has(spot.id)
    ) {
      return false;
    }
    seen.add(spot.id);
    return true;
  });
  if (category !== undefined) {
    return matching.slice(0, count);
  }
  const kinds = new Set<string>();
  const firsts = matching.filter(spot => {
    const first = !kinds.has(spot.category);
    kinds.add(spot.category);
    return first;
  });
  const others = matching.filter(spot => !firsts.includes(spot));
  const picked = new Set([...firsts, ...others].slice(0, count));
  return matching.filter(spot => picked.has(spot));
}
