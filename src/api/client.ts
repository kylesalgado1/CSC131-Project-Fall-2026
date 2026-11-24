import { VerdictRequest, VerdictResponse } from './types';

export type ApiErrorKind =
  | 'network'
  | 'no_coverage'
  | 'routing_unavailable'
  | 'bad_request'
  | 'search_unavailable'
  | 'rate_limited'
  | 'server';

/** A failure the screen can explain to the user in plain words. */
export class ApiError extends Error {
  constructor(readonly kind: ApiErrorKind, message: string) {
    super(message);
    this.name = 'ApiError';
  }
}

export interface FetchVerdictOptions {
  fetchFn?: typeof fetch;
  /** Give up after this long. A new trip can take a few seconds. */
  timeoutMs?: number;
}

const STATUS_KIND: Record<number, ApiErrorKind> = {
  400: 'bad_request',
  422: 'no_coverage',
  429: 'rate_limited',
  502: 'routing_unavailable',
};

/** The words for a failure, shared by everything that talks to the server. */
export const errorFor = (kind: ApiErrorKind): ApiError =>
  new ApiError(
    kind,
    kind === 'network'
      ? `${STATUS_MESSAGE.network} Check that the backend is running and that this phone is on the same Wi-Fi.`
      : STATUS_MESSAGE[kind],
  );

export const errorForStatus = (status: number): ApiError =>
  errorFor(STATUS_KIND[status] ?? 'server');

const STATUS_MESSAGE: Record<ApiErrorKind, string> = {
  network: 'Could not reach the server.',
  no_coverage: 'There is not enough traffic data for this trip yet.',
  routing_unavailable: 'The routing service could not plan this trip.',
  bad_request: 'The server did not understand that request.',
  search_unavailable: 'Place search is not available right now.',
  rate_limited:
    'Too many requests from this network. Wait a minute and try again.',
  server: 'The server had a problem. Try again in a moment.',
};

export async function fetchVerdict(
  baseUrl: string,
  request: VerdictRequest,
  { fetchFn = fetch, timeoutMs = 20_000 }: FetchVerdictOptions = {},
): Promise<VerdictResponse> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetchFn(`${baseUrl}/verdict`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(request),
      signal: controller.signal,
    });
    if (!response.ok) {
      throw errorForStatus(response.status);
    }
    // Keep the timeout active while downloading and reading the answer too.
    return (await response.json()) as VerdictResponse;
  } catch (error) {
    if (error instanceof ApiError) {
      throw error;
    }
    throw errorFor('network');
  } finally {
    clearTimeout(timer);
  }
}
