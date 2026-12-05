import type { LatLng, VerdictRequest, VerdictResponse } from '../src/api/types';

export type DashboardMessage =
  | { type: 'account'; create?: boolean; onboarding?: boolean }
  | {
      type: 'reminder';
      departure?: { at: number; drive: number; lead: number };
    }
  | { type: 'departure-change'; before: number; after: number }
  | {
      type: 'device-verdict';
      id: string;
      destination: LatLng;
      arriveBy?: string;
      preferences?: VerdictRequest['preferences'];
      retryLocation?: boolean;
    };

export type DeviceVerdictReply =
  | { id: string; verdict: VerdictResponse }
  | { id: string; error: string; locationError?: boolean };

export class DashboardLocationError extends Error {}

const locationUnavailable =
  'Could not find your location. Try again, or choose a starting address instead.';

export function requestDeviceVerdict(
  destination: LatLng,
  arriveBy: string | undefined,
  preferences: VerdictRequest['preferences'],
  signal: AbortSignal,
  retryLocation = false,
): Promise<VerdictResponse> {
  return new Promise((resolve, reject) => {
    const id = String(Math.floor(Math.random() * Number.MAX_SAFE_INTEGER));
    const eventName = 'dashboard-device-verdict';
    const cleanup = () => {
      window.clearTimeout(timeout);
      window.removeEventListener(eventName, receive);
      signal.removeEventListener('abort', abort);
    };
    const abort = () => {
      cleanup();
      reject(new DOMException('Trip request cancelled', 'AbortError'));
    };
    function receive(event: Event) {
      const reply = (event as CustomEvent<DeviceVerdictReply>).detail;
      if (reply?.id !== id) {
        return;
      }
      cleanup();
      if ('verdict' in reply) {
        resolve(reply.verdict);
      } else {
        reject(
          reply.locationError
            ? new DashboardLocationError(reply.error)
            : new Error(reply.error),
        );
      }
    }
    const timeout = window.setTimeout(() => {
      cleanup();
      reject(new DashboardLocationError(locationUnavailable));
    }, 75_000);
    window.addEventListener(eventName, receive);
    signal.addEventListener('abort', abort, { once: true });
    if (signal.aborted) {
      abort();
    } else if (
      !sendDashboardMessage({
        type: 'device-verdict',
        id,
        destination,
        arriveBy,
        preferences,
        retryLocation,
      })
    ) {
      cleanup();
      reject(new DashboardLocationError(locationUnavailable));
    }
  });
}

export function sendDashboardMessage(message: DashboardMessage): boolean {
  const host = (
    window as Window & {
      ReactNativeWebView?: { postMessage(message: string): void };
    }
  ).ReactNativeWebView;
  if (!host) {
    return false;
  }
  host.postMessage(JSON.stringify(message));
  return true;
}
