import AsyncStorage from '@react-native-async-storage/async-storage';
import { Place } from '../api/types';
import { SavedPlace, Start, Trip } from './types';

const TRIP_KEY = 'waitItOut.trip.v1';
const SAVED_PLACES_KEY = 'waitItOut.savedPlaces.v1';
const RECENT_TRIPS_KEY = 'waitItOut.recentTrips.v1';
const RECENTS_KEY = 'waitItOut.recents.v1';
export const MAX_RECENTS = 5;

export const isPlace = (value: unknown): value is Place => {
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

/** Reads saved JSON. Anything missing or damaged is treated as not saved. */
async function read(key: string): Promise<unknown> {
  try {
    const text = await AsyncStorage.getItem(key);
    return text ? JSON.parse(text) : undefined;
  } catch {
    return undefined;
  }
}

/** Saving is a convenience: a failure must never break the app. */
async function write(key: string, value: unknown): Promise<void> {
  try {
    await AsyncStorage.setItem(key, JSON.stringify(value));
  } catch {
    // Nothing to do. The trip just will not be remembered next time.
  }
}

/** A saved start: the phone's position, or a place. */
export function parseStart(value: unknown): Start | undefined {
  const start = value as { kind?: string; place?: unknown } | undefined;
  if (start?.kind === 'current') {
    return { kind: 'current' };
  }
  if (start?.kind === 'place' && isPlace(start.place)) {
    return { kind: 'place', place: start.place };
  }
  return undefined;
}

function parseTrip(value: unknown): Trip | undefined {
  const saved = value as { from?: unknown; to?: unknown } | undefined;
  const from = parseStart(saved?.from);
  if (!from) {
    return undefined;
  }
  return { from, to: isPlace(saved!.to) ? saved!.to : undefined };
}

export async function loadTrip(): Promise<Trip | undefined> {
  return parseTrip(await read(TRIP_KEY));
}

export type RecentTrip = Trip & { to: Place };

export const recentTripKey = ({ from, to }: RecentTrip): string =>
  JSON.stringify([
    from.kind === 'current' ? null : [from.place.lat, from.place.lng],
    [to.lat, to.lng],
  ]);

export async function loadRecentTrips(): Promise<RecentTrip[]> {
  const saved = await read(RECENT_TRIPS_KEY);
  return Array.isArray(saved)
    ? saved
        .map(parseTrip)
        .filter((trip): trip is RecentTrip => !!trip?.to)
        .slice(0, MAX_RECENTS)
    : [];
}

export const saveRecentTrips = (trips: RecentTrip[]): Promise<void> =>
  write(RECENT_TRIPS_KEY, trips);

export const saveTrip = (trip: Trip): Promise<void> => write(TRIP_KEY, trip);

export async function loadRecents(): Promise<Place[]> {
  const saved = await read(RECENTS_KEY);
  return Array.isArray(saved)
    ? saved.filter(isPlace).slice(0, MAX_RECENTS)
    : [];
}

/** Puts a place first in the recents, without repeating it. */
export function withRecent(recents: Place[], place: Place): Place[] {
  const rest = recents.filter(
    r => r.id !== place.id && !(r.lat === place.lat && r.lng === place.lng),
  );
  return [place, ...rest].slice(0, MAX_RECENTS);
}

export const saveRecents = (recents: Place[]): Promise<void> =>
  write(RECENTS_KEY, recents);

function isSavedPlace(value: unknown): value is SavedPlace {
  const saved = value as Partial<SavedPlace> | null;
  return (
    typeof saved?.name === 'string' &&
    !!saved.name.trim() &&
    isPlace(saved.place)
  );
}

export async function loadSavedPlaces(): Promise<SavedPlace[]> {
  const saved = await read(SAVED_PLACES_KEY);
  return Array.isArray(saved) ? saved.filter(isSavedPlace) : [];
}

export const saveSavedPlaces = (places: SavedPlace[]): Promise<void> =>
  write(SAVED_PLACES_KEY, places);
