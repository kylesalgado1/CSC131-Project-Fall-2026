import { useCallback, useEffect, useState } from 'react';
import { Place } from '../api/types';
import {
  loadRecents,
  loadSavedPlaces,
  loadTrip,
  saveRecents,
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
  const [recents, setRecents] = useState<Place[]>([]);
  const [savedPlaces, setSavedPlaces] = useState<SavedPlace[]>([]);
  const [ready, setReady] = useState(false);

  useEffect(() => {
    let alive = true;
    Promise.all([loadTrip(), loadRecents(), loadSavedPlaces()]).then(
      ([saved, lately, places]) => {
        if (!alive) {
          return;
        }
        if (saved) {
          setTrip(saved);
        }
        setRecents(lately);
        setSavedPlaces(places);
        setReady(true);
      },
    );
    return () => {
      alive = false;
    };
  }, []);

  // Only after loading, or a fresh trip would overwrite the saved one.
  useEffect(() => {
    if (ready) {
      saveTrip(trip);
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
    savedPlaces,
    setSavedPlaces,
    ready,
    setFrom,
    setTo,
    swap,
  };
}
