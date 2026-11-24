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
import { PredictionProviders } from '../prediction/predict';
import { NoBaselineCoverageError } from '../prediction/providers/pems/provider';
import { RoutingError } from '../prediction/providers/routing/types';
import { DEFAULT_PREFERENCES, Goal } from '../prediction/types';

export interface ServerDeps {
  providers: PredictionProviders;
  /** Place search for choosing a start and destination. Absent when not set up. */
  places?: PlaceSearch;
  /** The server's clock decides "now". Overridable for tests. */
  now?: () => Date;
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
   * header, and only the hops added by trusted proxies are real.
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
          goal: { enum: ['minimize_time', 'arrive_by'] },
          // Story 6-2: 15 minutes to 3 hours.
          maxWaitMinutes: { type: 'integer', minimum: 15, maximum: 180 },
          minSavingsMinutes: { type: 'integer', minimum: 0, maximum: 180 },
        },
      },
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
  now = () => new Date(),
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

    // TEMPORARY: how requests reach the server through Render's proxies, to
    // set the rate limit's proxy hops. Reports counts and header names only,
    // never addresses. Remove once TRUST_PROXY_HOPS is settled.
    api.get(
      '/debug/proxy-hops',
      { config: { rateLimit: false } },
      async (request, reply) => {
        const chain = String(request.headers['x-forwarded-for'] ?? '')
          .split(',')
          .map(part => part.trim())
          .filter(Boolean);
        const cf = request.headers['cf-connecting-ip'];
        const cfIndex = typeof cf === 'string' ? chain.lastIndexOf(cf) : -1;
        return reply.header('cache-control', 'no-store').send({
          forwardedForEntries: chain.length,
          // Counted from the right: 0 is the hop nearest the server.
          cloudflareCallerHopFromRight:
            cfIndex === -1 ? null : chain.length - 1 - cfIndex,
          proxyHeaders: Object.keys(request.headers)
            .filter(name =>
              /^(x-forwarded-|x-real-ip|forwarded|cf-|true-client-ip|rndr-|via)/.test(
                name,
              ),
            )
            .sort(),
        });
      },
    );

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
  });

  return app;
}
