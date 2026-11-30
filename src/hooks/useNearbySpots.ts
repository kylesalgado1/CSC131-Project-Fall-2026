import { useEffect, useState } from 'react';
import { isAbort, searchPlaces } from '../api/places';
import { LatLng, Place } from '../api/types';
import { distanceMiles } from '../lib/waitPlan';

/**
 * The kinds of place offered for a wait, each found by one search.
 * `minMinutes` is the least time there that makes the trip worth it.
 * Only kinds marked `business` can be pointed out as local.
 */
export const SPOT_CATEGORIES = [
  {
    id: 'cafe',
    label: 'Cafes',
    noun: 'Cafe',
    query: 'cafe',
    minMinutes: 10,
    business: true,
  },
  {
    id: 'food',
    label: 'Food',
    noun: 'Food',
    query: 'restaurant',
    minMinutes: 25,
    business: true,
  },
  { id: 'park', label: 'Parks', noun: 'Park', query: 'park', minMinutes: 15 },
  {
    id: 'books',
    label: 'Bookstores',
    noun: 'Bookstore',
    query: 'bookstore',
    minMinutes: 15,
    business: true,
  },
  {
    id: 'study',
    label: 'Study',
    noun: 'Library',
    query: 'library',
    minMinutes: 20,
  },
  {
    id: 'fitness',
    label: 'Fitness',
    noun: 'Gym',
    query: 'gym',
    minMinutes: 40,
    business: true,
  },
  {
    id: 'events',
    label: 'Events',
    noun: 'Event venue',
    query: 'event venue',
    minMinutes: 30,
  },
] as const;

export type SpotCategory = (typeof SPOT_CATEGORIES)[number]['id'];

/** Search results further away than this are not somewhere to wait. */
export const MAX_SPOT_MILES = 5;

/** A local business is listed ahead of others up to this much closer. */
export const LOCAL_PREFERENCE_MILES = 0.25;

/** A business not known to be part of a chain. */
export const isLocalBusiness = (spot: Spot): boolean => {
  const kind = SPOT_CATEGORIES.find(c => c.id === spot.category);
  return spot.local === true && kind !== undefined && 'business' in kind;
};

const rank = (spot: Spot): number =>
  spot.miles - (isLocalBusiness(spot) ? LOCAL_PREFERENCE_MILES : 0);

export interface Spot extends Place {
  miles: number;
  category: SpotCategory;
}

export interface NearbySpotsState {
  spots: Spot[];
  loading: boolean;
  error?: Error;
}

interface Options {
  /** Look only while this is true, which is while the advice is to wait. */
  active: boolean;
  baseUrl: string;
  /** Origin the user chose for this trip, including an already-authorized fix. */
  located?: LatLng;
  fetchFn?: typeof fetch;
}

type Found = PromiseSettledResult<{ id: SpotCategory; places: Place[] }>;

/**
 * Every category match within reach, closest first, with local businesses
 * moved ahead of others that are only a little closer.
 */
function nearest(here: LatLng, found: Found[]): Spot[] {
  return found
    .flatMap(result =>
      result.status === 'fulfilled'
        ? result.value.places.map(place => ({
            ...place,
            category: result.value.id,
            miles: distanceMiles(here, place),
          }))
        : [],
    )
    .filter(spot => spot.miles <= MAX_SPOT_MILES)
    .sort((a, b) => rank(a) - rank(b));
}

/**
 * Places close to where the phone is, to spend a wait at, in the order to
 * suggest them, from every category at once. Looks once each time `active` turns on, not on
 * every refresh of the advice.
 */
export function useNearbySpots({
  active,
  baseUrl,
  located,
  fetchFn,
}: Options): NearbySpotsState {
  const [state, setState] = useState<NearbySpotsState>({
    spots: [],
    loading: false,
  });
  const lat = located?.lat;
  const lng = located?.lng;

  useEffect(() => {
    if (!active || lat === undefined || lng === undefined) {
      setState({ spots: [], loading: false });
      return undefined;
    }
    const controller = new AbortController();
    setState({ spots: [], loading: true });
    (async () => {
      try {
        const here = { lat, lng };
        const found = await Promise.allSettled(
          SPOT_CATEGORIES.map(({ id, query }) =>
            searchPlaces(baseUrl, query, here, {
              fetchFn,
              signal: controller.signal,
            }).then(places => ({ id, places })),
          ),
        );
        if (controller.signal.aborted) {
          return;
        }
        const failed = found.filter(r => r.status === 'rejected');
        if (failed.length === found.length) {
          throw (failed[0] as PromiseRejectedResult).reason;
        }
        setState({ spots: nearest(here, found), loading: false });
      } catch (error) {
        if (!controller.signal.aborted && !isAbort(error)) {
          setState({
            spots: [],
            loading: false,
            error: error instanceof Error ? error : new Error(String(error)),
          });
        }
      }
    })();
    return () => controller.abort();
    // `fetchFn` is fixed for the life of the screen.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [active, baseUrl, lat, lng]);

  return state;
}
