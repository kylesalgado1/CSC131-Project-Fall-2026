import AsyncStorage from '@react-native-async-storage/async-storage';
import { Place } from '../api/types';
import { dateKey, parseDateKey } from '../lib/calendarDays';
import { ClockTime } from '../lib/clockTime';
import { Start } from './types';

/**
 * Trips planned ahead in the Trips tab: a drive with an arrival time, once
 * or on repeat. They are saved on the phone.
 */

export type Repeat = 'once' | 'weekdays' | 'custom';

/** The colors a trip can be marked with on the calendar. */
export const TRIP_COLORS = {
  Blue: '#528bff',
  Purple: '#a578f5',
  Pink: '#ed6399',
  Orange: '#f29a48',
  Green: '#48c490',
} as const;
export type TripColor = keyof typeof TRIP_COLORS;
export const DEFAULT_TRIP_COLOR: TripColor = 'Blue';

export interface ScheduledTrip {
  id: string;
  /** What the user calls it. Falls back to the destination's name. */
  name: string;
  from: Start;
  to: Place;
  /** "YYYY-MM-DD": the day of a one-time trip, or when a repeat starts. */
  date: string;
  /** When to be there. */
  arrival: Pick<ClockTime, 'hour' | 'minute'>;
  repeat: Repeat;
  /** Days of the week for a custom repeat, 0 for Sunday. */
  days: number[];
  color: TripColor;
}

export const WEEKDAYS = [1, 2, 3, 4, 5];

/** True when the trip happens on that day. */
export function happensOn(trip: ScheduledTrip, day: string): boolean {
  if (day < trip.date) {
    return false;
  }
  const weekday = parseDateKey(day).getDay();
  switch (trip.repeat) {
    case 'once':
      return day === trip.date;
    case 'weekdays':
      return WEEKDAYS.includes(weekday);
    case 'custom':
      return trip.days.includes(weekday);
  }
}

/** The moment the trip needs to arrive on a given day. */
export function arrivalOn(trip: ScheduledTrip, day: string): Date {
  const at = parseDateKey(day);
  at.setHours(trip.arrival.hour, trip.arrival.minute, 0, 0);
  return at;
}

/** The day `count` days after a "YYYY-MM-DD" day. */
export function addDays(day: string, count: number): string {
  const date = parseDateKey(day);
  date.setDate(date.getDate() + count);
  return dateKey(date);
}

/** The trips on a day, earliest arrival first. */
export const tripsOn = (trips: ScheduledTrip[], day: string): ScheduledTrip[] =>
  trips
    .filter(trip => happensOn(trip, day))
    .sort(
      (a, b) =>
        a.arrival.hour * 60 +
        a.arrival.minute -
        (b.arrival.hour * 60 + b.arrival.minute),
    );

/** One day's run of a trip. */
export interface Occurrence {
  trip: ScheduledTrip;
  day: string;
}

/** The next trip still to arrive, looking up to two weeks ahead. */
export function nextOccurrence(
  trips: ScheduledTrip[],
  now: Date,
  days = 15,
): Occurrence | undefined {
  const today = dateKey(now);
  for (let i = 0; i < days; i++) {
    const day = addDays(today, i);
    const trip = tripsOn(trips, day).find(
      item => arrivalOn(item, day).getTime() > now.getTime(),
    );
    if (trip) {
      return { trip, day };
    }
  }
  return undefined;
}

/** The first day on or after `from` that the trip happens, within a week. */
export function firstDay(trip: ScheduledTrip, from: string): string {
  const start = trip.date > from ? trip.date : from;
  for (let i = 0; i < 7; i++) {
    const day = addDays(start, i);
    if (happensOn(trip, day)) {
      return day;
    }
  }
  return trip.date;
}

export const repeatLabel = (trip: ScheduledTrip): string =>
  trip.repeat === 'once'
    ? 'One time'
    : trip.repeat === 'weekdays'
    ? 'Mon–Fri'
    : 'Custom repeat';

/** The arrive-by deadline a trip sets on a given day, for the verdict. */
export const arrivalTime = (trip: ScheduledTrip, day: string): ClockTime => ({
  ...trip.arrival,
  date: day,
});

const KEY = 'waitItOut.scheduledTrips.v1';

const isPlace = (value: unknown): value is Place => {
  const p = value as Place | null;
  return (
    !!p &&
    typeof p.id === 'string' &&
    typeof p.name === 'string' &&
    typeof p.address === 'string' &&
    Number.isFinite(p.lat) &&
    Number.isFinite(p.lng)
  );
};

function parse(value: unknown): ScheduledTrip | undefined {
  const t = value as Partial<ScheduledTrip> | null;
  const from = t?.from as { kind?: string; place?: unknown } | undefined;
  const start: Start | undefined =
    from?.kind === 'current'
      ? { kind: 'current' }
      : from?.kind === 'place' && isPlace(from.place)
      ? { kind: 'place', place: from.place }
      : undefined;
  if (
    !t ||
    typeof t.id !== 'string' ||
    typeof t.name !== 'string' ||
    !start ||
    !isPlace(t.to) ||
    typeof t.date !== 'string' ||
    !/^\d{4}-\d{2}-\d{2}$/.test(t.date) ||
    !Number.isInteger(t.arrival?.hour) ||
    !Number.isInteger(t.arrival?.minute) ||
    !['once', 'weekdays', 'custom'].includes(t.repeat as string)
  ) {
    return undefined;
  }
  return {
    id: t.id,
    name: t.name,
    from: start,
    to: t.to,
    date: t.date,
    arrival: { hour: t.arrival!.hour, minute: t.arrival!.minute },
    repeat: t.repeat as Repeat,
    days: Array.isArray(t.days)
      ? t.days.filter(d => Number.isInteger(d) && d >= 0 && d <= 6)
      : [],
    color:
      t.color && t.color in TRIP_COLORS
        ? (t.color as TripColor)
        : DEFAULT_TRIP_COLOR,
  };
}

/** The saved trips. Anything damaged is dropped rather than breaking the app. */
export async function loadScheduledTrips(): Promise<ScheduledTrip[]> {
  try {
    const saved = JSON.parse((await AsyncStorage.getItem(KEY)) ?? '[]');
    return Array.isArray(saved)
      ? saved.map(parse).filter((t): t is ScheduledTrip => !!t)
      : [];
  } catch {
    return [];
  }
}

export async function saveScheduledTrips(
  trips: ScheduledTrip[],
): Promise<void> {
  await AsyncStorage.setItem(KEY, JSON.stringify(trips)).catch(() => {});
}
