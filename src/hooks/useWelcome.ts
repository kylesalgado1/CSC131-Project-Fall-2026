import AsyncStorage from '@react-native-async-storage/async-storage';
import { useCallback, useEffect, useState } from 'react';

const KEY = 'waitItOut.welcome.v1';

/**
 * Whether to show the first-launch welcome: undefined until the phone says,
 * then true until the user finishes or skips it. `preview` always shows it.
 */
export function useWelcome(preview: boolean) {
  const [welcome, setWelcome] = useState<boolean | undefined>(
    preview ? true : undefined,
  );
  useEffect(() => {
    if (preview) {
      return;
    }
    let active = true;
    AsyncStorage.getItem(KEY)
      .catch(() => null)
      .then(value => {
        if (active) {
          setWelcome(value !== 'done');
        }
      });
    return () => {
      active = false;
    };
  }, [preview]);
  const finish = useCallback(() => {
    setWelcome(false);
    AsyncStorage.setItem(KEY, 'done').catch(() => {});
  }, []);
  /** Shows it again, such as from the demo options. */
  const replay = useCallback(() => setWelcome(true), []);
  return { welcome, finish, replay };
}
