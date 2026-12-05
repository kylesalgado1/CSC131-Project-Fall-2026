import { useCallback, useEffect, useState } from 'react';
import { Place } from '../api/types';
import {
  loadRecents,
  loadRecentTrips,
  MAX_RECENTS,
  RecentTrip,
  recentTripKey,
  loadSavedPlaces,
  loadTrip,
  saveRecents,
  saveRecentTrips,
  saveSavedPlaces,
  saveTrip,
  withRecent,
} from '../trip/storage';
import { SavedPlace, Start, swapped, Trip } from '../trip/types';

const FRESH: Trip = { from: { kind: 'current' } };

/**
 * The trip being planned, and the places used lately. Both are remembered on
 * the phone, so reopening the app picks up where the user left off.
 */
export function useTrip() {
  const [trip, setTrip] = useState<Trip>(FRESH);
  const [recentTrips, setRecentTrips] = useState<RecentTrip[]>([]);
  const [recents, setRecents] = useState<Place[]>([]);
  const [savedPlaces, setSavedPlaces] = useState<SavedPlace[]>([]);
  const [ready, setReady] = useState(false);

  useEffect(() => {
    let alive = true;
    Promise.all([
      loadTrip(),
      loadRecents(),
      loadSavedPlaces(),
      loadRecentTrips(),
    ]).then(([saved, lately, places, trips]) => {
      if (!alive) {
        return;
      }
      if (saved) {
        setTrip(saved);
      }
      setRecents(lately);
      setSavedPlaces(places);
      setRecentTrips(trips);
      setReady(true);
    });
    return () => {
      alive = false;
    };
  }, []);

  // Only after loading, or a fresh trip would overwrite the saved one.
  useEffect(() => {
    if (ready) {
      saveTrip(trip);
      if (trip.to) {
        const completeTrip = { from: trip.from, to: trip.to };
        const key = recentTripKey(completeTrip);
        setRecentTrips(current =>
          current.length && recentTripKey(current[0]) === key
            ? current
            : [
                completeTrip,
                ...current.filter(item => recentTripKey(item) !== key),
              ].slice(0, MAX_RECENTS),
        );
      }
    }
  }, [trip, ready]);
  useEffect(() => {
    if (ready) {
      saveRecents(recents);
    }
  }, [recents, ready]);

  useEffect(() => {
    if (ready) {
      saveSavedPlaces(savedPlaces);
    }
  }, [savedPlaces, ready]);

  useEffect(() => {
    if (ready) {
      saveRecentTrips(recentTrips);
    }
  }, [recentTrips, ready]);

  const remember = useCallback((place: Place) => {
    setRecents(current => withRecent(current, place));
  }, []);

  const setFrom = useCallback(
    (from: Start) => {
      setTrip(current => ({ ...current, from }));
      if (from.kind === 'place') {
        remember(from.place);
      }
    },
    [remember],
  );

  const setTo = useCallback(
    (to: Place, from?: Start) => {
      setTrip(current => ({ from: from ?? current.from, to }));
      remember(to);
    },
    [remember],
  );

  const swap = useCallback(() => {
    setTrip(current => swapped(current) ?? current);
  }, []);

  return {
    trip,
    recents,
    recentTrips,
    savedPlaces,
    setSavedPlaces,
    ready,
    setFrom,
    setTo,
    swap,
  };
}
