import rateLimit from '@fastify/rate-limit';
import Fastify, {
  FastifyInstance,
  LogController,
  FastifyReply,
  FastifyRequest,
  FastifyServerOptions,
} from 'fastify';
import { getVerdict } from '../prediction';
import { bearerToken, InvalidTokenError, TokenVerifier } from './auth';
import { CONFIRMED_PAGE } from './confirmedPage';
import { PlaceSearch, SearchError } from '../places/types';
import { attributeDelay, remeasureCongestion } from '../prediction/congestion';
import { remeasureGuidance } from '../prediction/guidance';
import { PredictionProviders } from '../prediction/predict';
import { NoBaselineCoverageError } from '../prediction/providers/pems/provider';
import {
  RoutePathProvider,
  RoutingError,
} from '../prediction/providers/routing/types';
import { DEFAULT_PREFERENCES, Goal, LatLng } from '../prediction/types';
import { ApiError, RateLimitedError } from '../trips/errors';
import { TripService } from '../trips/service';
import { TickReport } from '../trips/types';
import { registerTripRoutes } from './tripRoutes';

export interface ServerDeps {
  providers: PredictionProviders;
  /** Place search for choosing a start and destination. Absent when not set up. */
  places?: PlaceSearch;
  /** Route geometry for drawing a trip on a map. Absent when not set up. */
  paths?: RoutePathProvider;
  /** The server's clock decides "now". Overridable for tests. */
  now?: () => Date;
  /**
   * The device registry and monitored trips. Absent, the server has no
   * device, trip or monitoring routes at all.
   */
  trips?: TripService;
  /** The secret for POST /internal/monitor/tick. Absent: the route is a 404. */
  tickSecret?: string;
  /** Runs one monitoring tick. Absent when this server runs no monitor. */
  tick?: () => Promise<TickReport>;
  /**
   * How many trip lists one device may send in an hour. Absent: the usual
   * limit (see tripRoutes.ts).
   */
  tripSyncsPerHour?: number;
  /** Checks sign-in tokens. Absent when accounts are not set up. */
  auth?: TokenVerifier;
  /** Requests allowed per address per minute, or false for none (tests). */
  limits?: RequestLimits | false;
  /** Fastify's logger. Off by default, so tests stay quiet. */
  logger?: FastifyServerOptions['logger'];
  /**
   * How many proxies in front of the server to trust when reading the
   * caller's address from X-Forwarded-For. Needed behind a proxy such as
   * Render's, or every caller looks like the proxy and shares one limit.
   * Trust no more than are really there: a client can put any address in the
   * header, and only the hops added by trusted proxies are real. The trip
   * routes' limit on new devices per address reads the same address.
   */
  trustProxy?: number;
}

export interface RequestLimits {
  /** Any route. Place search fires as the user types, so this is generous. */
  perMinute: number;
  /** A new trip costs about 8 TomTom requests, so verdicts get less. */
  verdictPerMinute: number;
}

/**
 * The API has no login, so anyone with its address can spend the TomTom
 * quota (about 2,500 requests a day). These limits keep one caller from
 * using it all. A phone refreshes its verdict every 5 minutes, so real use is
 * far below them.
 */
export const DEFAULT_LIMITS: RequestLimits = {
  perMinute: 120,
  verdictPerMinute: 20,
};

interface VerdictBody {
  origin: { lat: number; lng: number };
  destination: { lat: number; lng: number };
  arriveBy?: string;
  leaveBy?: string;
  leaveAfter?: string;
  preferences?: {
    goal?: Goal;
    maxWaitMinutes?: number;
    minSavingsMinutes?: number;
  };
}

interface RouteBody {
  origin: LatLng;
  destination: LatLng;
}

/** The most points a route's path is sent with. */
export const MAX_ROUTE_POINTS = 400;

const point = {
  type: 'object',
  required: ['lat', 'lng'],
  additionalProperties: false,
  properties: {
    lat: { type: 'number', minimum: -90, maximum: 90 },
    lng: { type: 'number', minimum: -180, maximum: 180 },
  },
} as const;

const verdictSchema = {
  body: {
    type: 'object',
    required: ['origin', 'destination'],
    additionalProperties: false,
    properties: {
      origin: point,
      destination: point,
      arriveBy: { type: 'string', format: 'date-time' },
      leaveBy: { type: 'string', format: 'date-time' },
      leaveAfter: { type: 'string', format: 'date-time' },
      preferences: {
        type: 'object',
        additionalProperties: false,
        properties: {
          goal: { enum: ['balance', 'minimize_time', 'arrive_by'] },
          // Story 6-2: 15 minutes to 3 hours.
          maxWaitMinutes: { type: 'integer', minimum: 15, maximum: 180 },
          minSavingsMinutes: { type: 'integer', minimum: 0, maximum: 180 },
        },
      },
    },
  },
} as const;

const routeSchema = {
  body: {
    type: 'object',
    required: ['origin', 'destination'],
    additionalProperties: false,
    properties: {
      origin: point,
      destination: point,
    },
  },
} as const;

const placesSchema = {
  querystring: {
    type: 'object',
    required: ['q'],
    additionalProperties: false,
    properties: {
      // The app waits for 3 characters; 2 is the least worth asking about.
      q: { type: 'string', minLength: 2, maxLength: 100 },
      lat: { type: 'number', minimum: -90, maximum: 90 },
      lng: { type: 'number', minimum: -180, maximum: 180 },
    },
  },
} as const;

/**
 * Which points of a path of `length` points are kept when it is thinned to
 * at most `max`: their indexes, in order, evenly spaced by index, always
 * with the first and the last. Every index when the path is already short
 * enough. Anything measured along the full path is carried over to the
 * thinned one through these.
 */
export function sampleIndices(
  length: number,
  max = MAX_ROUTE_POINTS,
): number[] {
  // Fewer than two cannot keep both ends.
  const count = Math.max(2, Math.floor(max));
  if (length <= count) {
    return Array.from({ length }, (_, i) => i);
  }
  const stride = (length - 1) / (count - 1);
  return Array.from({ length: count }, (_, i) => Math.round(i * stride));
}

/**
 * Thins a path to at most `max` points, evenly spaced along it, always
 * keeping the first and the last. A path that is already short enough is
 * returned as it is.
 */
export function samplePath(points: LatLng[], max = MAX_ROUTE_POINTS): LatLng[] {
  const kept = sampleIndices(points.length, max);
  return kept.length === points.length ? points : kept.map(i => points[i]);
}

/**
 * Every failure leaves through here. Expected ones get a clear message;
 * unexpected ones are logged and never shown to the client.
 */
function sendError(
  error: Error,
  request: FastifyRequest,
  reply: FastifyReply,
): FastifyReply {
  if ((error as { statusCode?: number }).statusCode === 429) {
    return reply.code(429).send({
      error: 'rate_limited',
      message: 'Too many requests. Wait a minute and try again.',
    });
  }
  if (error instanceof InvalidTokenError) {
    return reply
      .code(401)
      .send({ error: 'unauthorized', message: error.message });
  }
  if (error instanceof NoBaselineCoverageError) {
    return reply.code(422).send({
      error: 'no_coverage',
      message: 'There is not enough traffic data for this route yet.',
    });
  }
  if (error instanceof RoutingError) {
    request.log.error(error);
    return reply.code(502).send({
      error: 'routing_unavailable',
      message: 'The routing service could not plan this trip.',
    });
  }
  if (error instanceof SearchError) {
    request.log.error(error);
    return reply.code(502).send({
      error: 'search_unavailable',
      message: 'Place search is not available right now.',
    });
  }
  if (error instanceof ApiError) {
    if (
      error instanceof RateLimitedError &&
      error.retryAfterSeconds !== undefined
    ) {
      reply.header('retry-after', error.retryAfterSeconds);
    }
    return reply
      .code(error.status)
      .send({ error: error.code, message: error.message, ...error.details });
  }
  const status = (error as { statusCode?: number }).statusCode ?? 500;
  if (status >= 500) {
    request.log.error(error);
    return reply
      .code(500)
      .send({ error: 'internal', message: 'Something went wrong.' });
  }
  return reply
    .code(status)
    .send({ error: 'bad_request', message: (error as Error).message });
}

export function buildServer({
  providers,
  places,
  paths,
  now = () => new Date(),
  trips,
  tickSecret,
  tick,
  tripSyncsPerHour,
  auth,
  limits = DEFAULT_LIMITS,
  logger = false,
  trustProxy = 0,
}: ServerDeps): FastifyInstance {
  const app = Fastify({
    logger,
    // The README promises the server never logs requests or coordinates, so
    // only errors are logged, and they carry no request details.
    logController: new LogController({ disableRequestLogging: true }),
    // Trust the nearest `trustProxy` hops, counting back from this server.
    trustProxy: (_address: string, hop: number) => hop < trustProxy,
  });
  // Every route after this counts against the caller's limit. Counts are kept
  // in memory, which is fine for a single server.
  if (limits) {
    app.register(rateLimit, { max: limits.perMinute, timeWindow: '1 minute' });
  }
  const verdictLimit = limits
    ? { rateLimit: { max: limits.verdictPerMinute, timeWindow: '1 minute' } }
    : {};

  app.setErrorHandler(sendError);

  // Routes go in a plugin so they load after the rate limiter: it only applies
  // to routes declared once it is ready.
  app.register(async api => {
    api.get('/health', { config: { rateLimit: false } }, async () => ({
      status: 'ok',
    }));

    // Where a confirmation email's link lands: the Supabase project's Site URL.
    api.get('/auth/confirmed', async (_request, reply) =>
      reply
        .type('text/html; charset=utf-8')
        .header('cache-control', 'no-store')
        .header('referrer-policy', 'no-referrer')
        .header(
          'content-security-policy',
          "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        )
        .send(CONFIRMED_PAGE),
    );

    // Who is signed in. Everything else works without an account (story 8-2),
    // so this is the only route that needs one, for now.
    api.get('/me', async (request, reply) => {
      if (!auth) {
        return reply.code(503).send({
          error: 'accounts_unavailable',
          message: 'Accounts are not set up on this server.',
        });
      }
      const token = bearerToken(request.headers.authorization);
      if (!token) {
        throw new InvalidTokenError('Sign in first.');
      }
      return auth.verify(token);
    });

    api.get<{ Querystring: { q: string; lat?: number; lng?: number } }>(
      '/places',
      { schema: placesSchema },
      async (request, reply) => {
        if (!places) {
          return reply.code(503).send({
            error: 'search_unavailable',
            message: 'Place search is not set up on this server.',
          });
        }
        const { q, lat, lng } = request.query;
        if ((lat === undefined) !== (lng === undefined)) {
          return reply.code(400).send({
            error: 'bad_request',
            message: 'Give both lat and lng, or neither.',
          });
        }
        const near =
          lat === undefined ? undefined : { lat, lng: lng as number };
        return { places: await places.search(q, near) };
      },
    );

    api.post<{ Body: VerdictBody }>(
      '/verdict',
      { schema: verdictSchema, config: verdictLimit },
      async request => {
        const {
          origin,
          destination,
          arriveBy,
          leaveBy,
          leaveAfter,
          preferences,
        } = request.body;
        return getVerdict(
          {
            route: { origin, destination },
            now: now(),
            preferences: {
              ...DEFAULT_PREFERENCES,
              // With a deadline the aim is to arrive just in time; without one,
              // to wait only when traffic clears. A client can still say which.
              goal: arriveBy ? 'arrive_by' : 'minimize_time',
              ...preferences,
              ...(arriveBy ? { arriveBy: new Date(arriveBy) } : {}),
              ...(leaveBy ? { leaveBy: new Date(leaveBy) } : {}),
              ...(leaveAfter ? { leaveAfter: new Date(leaveAfter) } : {}),
            },
          },
          providers,
        );
      },
    );

    // One route answer can cost a routing call, like a verdict's, but the
    // driving map asks again only after a reroute, so the general limit is
    // enough.
    api.post<{ Body: RouteBody }>(
      '/route',
      { schema: routeSchema },
      async (request, reply) => {
        if (!paths) {
          return reply.code(503).send({
            error: 'route_unavailable',
            message: 'Route geometry is not set up on this server.',
          });
        }
        const { origin, destination } = request.body;
        const path = await paths.getPath({ origin, destination });
        if (path.points.length < 2) {
          throw new RoutingError('The routing service returned no path');
        }
        const kept = sampleIndices(path.points.length);
        // Measured again along the points sent, so a stretch lands where the
        // client draws it. Null is "unknown", which is not "clear".
        const congestion = path.congestion
          ? remeasureCongestion(path.congestion, path.points, kept)
          : null;
        return {
          // Only the coordinates leave, whatever else a service attached.
          points: kept.map(i => {
            const { lat, lng } = path.points[i];
            return { lat, lng };
          }),
          distanceMiles: path.distanceMiles,
          source: path.source ?? 'unknown',
          fallback: path.fallback === true,
          traffic: path.traffic ?? null,
          // With the delay no zone or minor stretch accounts for, against the
          // very traffic level sent beside it. Worked out on what is sent, so
          // a stretch thinning dropped counts as not placed. Live answers and
          // the fixture's both pass through here.
          congestion:
            congestion && attributeDelay(congestion, path.traffic ?? null),
          // Turn-by-turn directions, measured again through the same kept
          // points, so a turn lands on the same measure as the congestion.
          // Null when the router gave none. Independent of traffic.
          guidance: path.guidance
            ? remeasureGuidance(path.guidance, path.points, kept)
            : null,
        };
      },
    );

    if (trips) {
      registerTripRoutes(api, trips, {
        tickSecret,
        tick,
        now,
        tripSyncsPerHour,
      });
    }
  });

  return app;
}
