import * as Location from 'expo-location';
import { Alert } from 'react-native';
import { LatLng } from '../api/types';
import { fail, LocationError } from './errors';

function withTimeout<T>(work: Promise<T>, ms: number): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(fail('unavailable')), ms);
    work.then(
      value => {
        clearTimeout(timer);
        resolve(value);
      },
      error => {
        clearTimeout(timer);
        reject(error);
      },
    );
  });
}

let explanationSkipped = false;
let permissionRequest: Promise<void> | undefined;

export function allowLocationExplanationAgain(): void {
  explanationSkipped = false;
}

async function explainLocationPermission(): Promise<void> {
  const permission = await Location.getForegroundPermissionsAsync();
  if (permission.status === 'granted') {
    return;
  }
  if (permission.status === 'denied' && !permission.canAskAgain) {
    throw fail('denied');
  }
  if (explanationSkipped) {
    throw fail('not_shared');
  }
  const proceed = await new Promise<boolean>(resolve => {
    Alert.alert(
      'Use your current location?',
      'Wait It Out sends your location to its traffic service to estimate this trip. You can enter a starting address instead.',
      [
        {
          text: 'Use an address',
          style: 'cancel',
          onPress: () => resolve(false),
        },
        { text: 'Continue', onPress: () => resolve(true) },
      ],
      { cancelable: false },
    );
  });
  if (!proceed) {
    explanationSkipped = true;
    throw fail('not_shared');
  }
  if (
    (await Location.requestForegroundPermissionsAsync()).status !== 'granted'
  ) {
    explanationSkipped = true;
    throw fail('denied');
  }
}

/**
 * Where the phone is right now. Asks for permission the first time it is
 * needed, and only while the app is open. One reading, not ongoing tracking.
 */
export async function getCurrentLocation(timeoutMs = 15_000): Promise<LatLng> {
  permissionRequest ??= explainLocationPermission().finally(() => {
    permissionRequest = undefined;
  });
  await permissionRequest;
  if (!(await Location.hasServicesEnabledAsync())) {
    throw fail('services_off');
  }
  try {
    const position = await withTimeout(
      Location.getCurrentPositionAsync({
        accuracy: Location.Accuracy.Balanced,
      }),
      timeoutMs,
    );
    return { lat: position.coords.latitude, lng: position.coords.longitude };
  } catch (error) {
    throw error instanceof LocationError ? error : fail('unavailable');
  }
}

/**
 * The last position the phone knew, if permission was already given. Never
 * shows a prompt, so it is safe for hints such as ranking search results.
 */
export async function lastKnownLocation(): Promise<LatLng | undefined> {
  try {
    const permission = await Location.getForegroundPermissionsAsync();
    if (permission.status !== 'granted') {
      return undefined;
    }
    const position = await Location.getLastKnownPositionAsync();
    return position
      ? { lat: position.coords.latitude, lng: position.coords.longitude }
      : undefined;
  } catch {
    return undefined;
  }
}
