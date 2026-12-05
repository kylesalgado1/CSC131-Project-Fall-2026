import { Dispatch, SetStateAction, useEffect, useState } from 'react';

/**
 * State kept on the phone: loaded once, then saved on every change. Until it
 * loads it holds `initial`, and nothing is saved, so a slow load can never be
 * overwritten by the default.
 */
export function useStored<T>(
  load: () => Promise<T>,
  save: (value: T) => Promise<void>,
  initial: T,
): [T, Dispatch<SetStateAction<T>>, boolean] {
  const [value, setValue] = useState<T>(initial);
  const [ready, setReady] = useState(false);
  useEffect(() => {
    let active = true;
    load().then(loaded => {
      if (active) {
        setValue(loaded);
        setReady(true);
      }
    });
    return () => {
      active = false;
    };
    // The loader is fixed for the life of the screen.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  useEffect(() => {
    if (ready) {
      save(value);
    }
    // The saver is fixed for the life of the screen.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [value, ready]);
  return [value, setValue, ready];
}
