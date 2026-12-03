import type { Place, VerdictRequest, VerdictResponse } from '../src/api/types';
import { requestDeviceVerdict } from './dashboardHost';

export const livePreview =
  typeof window !== 'undefined' &&
  new URLSearchParams(window.location.search).get('live') === '1';

export const expoDashboard =
  livePreview &&
  new URLSearchParams(window.location.search).get('expo') === '1';

export const demoOrigin = 'Suisun City';
const demoCoordinates = { lat: 38.2383, lng: -122.0402 };

async function previewRequest<T>(
  path: string,
  options: RequestInit,
): Promise<T> {
  const response = await fetch(`/preview-api/${path}`, options);
  if (!response.ok) {
    if (response.status === 422) {
      throw new Error('Traffic coverage is unavailable for this trip.');
    }
    throw new Error('The live backend could not complete this request.');
  }
  return response.json() as Promise<T>;
}

export async function previewPlaces(query: string, signal: AbortSignal) {
  const result = await previewRequest<{ places: Place[] }>(
    `places?q=${encodeURIComponent(query)}`,
    { signal },
  );
  return result.places.slice(0, 5);
}

export async function previewVerdict(
  from: string,
  to: string,
  useCurrentLocation: boolean,
  arriveBy: number | undefined,
  preferences: VerdictRequest['preferences'],
  signal: AbortSignal,
  retryLocation = false,
) {
  const deadline = arriveBy ? new Date(arriveBy).toISOString() : undefined;
  if (expoDashboard && useCurrentLocation) {
    const [destination] = await previewPlaces(to, signal);
    if (!destination) {
      throw new Error('Try a more specific destination.');
    }
    return requestDeviceVerdict(
      { lat: destination.lat, lng: destination.lng },
      deadline,
      preferences,
      signal,
      retryLocation,
    );
  }

  const [origins, destinations] = await Promise.all([
    useCurrentLocation
      ? Promise.resolve([demoCoordinates])
      : previewPlaces(from, signal),
    previewPlaces(to, signal),
  ]);
  const [origin] = origins;
  const [destination] = destinations;
  if (!origin || !destination) {
    throw new Error('Try a more specific starting address or destination.');
  }
  const { lat: fromLat, lng: fromLng } = origin;
  const { lat: toLat, lng: toLng } = destination;
  return previewRequest<VerdictResponse>('verdict', {
    method: 'POST',
    signal,
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({
      origin: { lat: fromLat, lng: fromLng },
      destination: { lat: toLat, lng: toLng },
      arriveBy: deadline,
      preferences,
    }),
  });
}
