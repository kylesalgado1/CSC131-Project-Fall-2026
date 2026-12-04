import { FastifyInstance } from 'fastify';
import { buildServer } from '../api/server';
import { Database } from '../db/db';
import { runMigrations } from '../db/migrate';
import { createPgliteDatabase } from '../db/pglite';
import { CompositePlaceSearch } from '../places/compositePlaces';
import {
  compassDirection,
  CongestionSeverity,
  pathOffsets,
  pointAtOffset,
  resolveZones,
  RouteCongestion,
  zoneId,
} from '../prediction/congestion';
import {
  GUIDANCE_MANEUVERS,
  GuidanceManeuver,
  guidanceOn,
  roadLabel,
  RouteGuidance,
} from '../prediction/guidance';
import { PredictionProviders } from '../prediction/predict';
import { FakeBaselineProvider } from '../prediction/providers/fake';
import { liveUnavailable } from '../prediction/providers/live';
import {
  RoutePath,
  RoutePathProvider,
} from '../prediction/providers/routing/types';
import { TrafficReading, trafficReading } from '../prediction/traffic';
import { LatLng, Route } from '../prediction/types';
import { PushMessage, PushResult, PushSender } from '../push/apns';
import { BadRequestError } from '../trips/errors';
import { TickReport } from '../trips/types';
import { wireMonitoring } from '../trips/wiring';
import { distanceMeters, metersToMiles } from '../util/geo';
import { MINUTE_MS } from '../util/time';

/**
 * A whole backend with nothing real behind it, for controlled end-to-end
 * runs of the app: an in-memory database, traffic and a clock that do what
 * they are told, and a push sender that records instead of sending. Its
 * answers are labelled as fixture data (source.baseline is 'fixture'). It is
 * development tooling and must never be deployed: see serve-fixture.ts.
 */

/** The drive time the fixture starts with. */
export const FIXTURE_DRIVE_MINUTES = 25;

/** The farthest one request may move the fixture's clock while ticking. */
export const MAX_TICKED_MINUTES = 24 * 60;

/** The most congested stretches the fixture's route can be given at once. */
export const MAX_FIXTURE_ZONES = 20;

/** The most made-up turn-by-turn steps the fixture's route can be given. */
export const MAX_FIXTURE_STEPS = 50;

const PATH_POINTS = 9;

/** One alert the fixture would have sent. Device tokens are not kept. */
export interface FixturePush {
  /** The fixture's time when it was sent. */
  sentAt: string;
  /** The notification's id, as APNs would get it. */
  id: string;
  /** The trip row the alert collapses under. */
  collapseId: string;
  environment: 'sandbox' | 'production';
  expiresAt: string;
  /** The APNs payload: the title, the body and the trip it is about. */
  payload: object;
}

/**
 * One made-up congested stretch of the fixture's route, as POST
 * /fixture/congestion takes it and GET /fixture/state shows it.
 */
export interface FixtureCongestionZone {
  /** Where it starts, as a share of the route from 0 to 1. */
  startFraction: number;
  /** Where it ends, as a share of the route: after its start, at most 1. */
  endFraction: number;
  /**
   * How bad to say it is. The fixture grades nothing itself, but its zones
   * leave by the same rules as real ones (resolveZones): a moderate zone
   * whose delay is ten minutes or more, by itself or added up with the
   * moderate zones it touches, is sent as heavy, as a real server would.
   */
  severity: CongestionSeverity;
  /** The delay to report for it. Left out, the zone has no delay. */
  delayMinutes?: number;
  /** The display name to report, exactly as given. Left out, it has none. */
  roadName?: string;
}

/**
 * One made-up turn-by-turn step of the fixture's route, as POST
 * /fixture/guidance takes it.
 */
export interface FixtureGuidanceStep {
  /** Where the maneuver happens, as a share of the route from 0 to 1. */
  atFraction: number;
  maneuver: GuidanceManeuver;
  /** The road taken from there. Null (or blank) when unknown. */
  road: string | null;
}

/** What the fixture is doing, for GET /fixture/state. */
export interface FixtureState {
  now: string;
  driveMinutes: number;
  live: { available: boolean; extraMinutes: number };
  /**
   * The congested stretches the route is given. They are only sent with a
   * route while live conditions are available.
   */
  congestion: { zones: FixtureCongestionZone[] };
  /** How many alerts have been recorded. */
  pushes: number;
  /** Every stored trip as the monitor sees it. No coordinates or titles. */
  trips: Array<{
    id: string;
    status: string;
    phase: string;
    arriveBy: string;
    departAt: string | null;
    nextCheckAt: string | null;
    headsUpState: string;
    leaveSentAt: string | null;
    lateSentAt: string | null;
    updateCount: number;
    alerts: Array<{ kind: string; status: string; reason: string | null }>;
  }>;
}

/** A running fixture: the server, and the knobs its routes turn. */
export interface Fixture {
  app: FastifyInstance;
  /** The fixture's clock. */
  now(): Date;
  /** Runs one monitoring tick at the fixture's time. */
  tick(): Promise<TickReport>;
  /** Every alert recorded so far, oldest first. */
  pushes(): FixturePush[];
  state(): Promise<FixtureState>;
  close(): Promise<void>;
}

/** Records alerts instead of sending them. Every one is "accepted". */
class RecordingPushSender implements PushSender {
  readonly configured = true;
  readonly pushes: FixturePush[] = [];

  constructor(private readonly now: () => Date) {}

  async send(message: PushMessage): Promise<PushResult> {
    this.pushes.push({
      sentAt: this.now().toISOString(),
      id: message.id,
      collapseId: message.collapseId,
      environment: message.environment,
      expiresAt: message.expiresAt.toISOString(),
      payload: message.payload,
    });
    return { ok: true, apnsId: message.id };
  }
}

/**
 * A straight line from start to end, in a few points, tagged as made up.
 * It carries the fixture's traffic level and congestion, if any, as a live
 * route would.
 */
class FixturePathProvider implements RoutePathProvider {
  constructor(
    private readonly trafficNow: () => TrafficReading | null,
    private readonly congestionOn: (points: LatLng[]) => RouteCongestion | null,
    private readonly guidanceFor: (points: LatLng[]) => RouteGuidance | null,
  ) {}

  async getPath({ origin, destination }: Route): Promise<RoutePath> {
    const points = Array.from({ length: PATH_POINTS }, (_, i) => {
      const along = i / (PATH_POINTS - 1);
      return {
        lat: origin.lat + (destination.lat - origin.lat) * along,
        lng: origin.lng + (destination.lng - origin.lng) * along,
      };
    });
    return {
      points,
      distanceMiles: metersToMiles(distanceMeters(origin, destination)),
      source: 'fixture',
      traffic: this.trafficNow(),
      congestion: this.congestionOn(points),
      guidance: this.guidanceFor(points),
    };
  }
}

const iso = (ms: number | null): string | null =>
  ms === null ? null : new Date(Math.round(ms)).toISOString();

const epochMs = (column: string): string =>
  `(extract(epoch FROM ${column}) * 1000)::float8 AS ${column}`;

const clockSchema = {
  body: {
    type: 'object',
    additionalProperties: false,
    properties: {
      now: { type: 'string', format: 'date-time' },
      advanceMinutes: { type: 'number', minimum: 0, maximum: 8 * 24 * 60 },
      tick: { type: 'boolean' },
    },
  },
} as const;

const trafficSchema = {
  body: {
    type: 'object',
    required: ['driveMinutes'],
    additionalProperties: false,
    properties: {
      driveMinutes: { type: 'number', minimum: 1, maximum: 600 },
    },
  },
} as const;

const liveSchema = {
  body: {
    type: 'object',
    required: ['available'],
    additionalProperties: false,
    properties: {
      available: { type: 'boolean' },
      extraMinutes: { type: 'number', minimum: 0, maximum: 600 },
    },
  },
} as const;

const congestionSchema = {
  body: {
    type: 'object',
    required: ['zones'],
    additionalProperties: false,
    properties: {
      zones: {
        type: 'array',
        maxItems: MAX_FIXTURE_ZONES,
        items: {
          type: 'object',
          required: ['startFraction', 'endFraction', 'severity'],
          additionalProperties: false,
          properties: {
            startFraction: { type: 'number', minimum: 0, maximum: 1 },
            endFraction: { type: 'number', minimum: 0, maximum: 1 },
            severity: { enum: ['moderate', 'heavy'] },
            delayMinutes: { type: 'number', exclusiveMinimum: 0, maximum: 600 },
            roadName: { type: 'string', minLength: 1, maxLength: 80 },
          },
        },
      },
    },
  },
} as const;

const guidanceSchema = {
  body: {
    type: 'object',
    required: ['steps'],
    additionalProperties: false,
    properties: {
      steps: {
        type: 'array',
        maxItems: MAX_FIXTURE_STEPS,
        items: {
          type: 'object',
          required: ['atFraction', 'maneuver', 'road'],
          additionalProperties: false,
          properties: {
            atFraction: { type: 'number', minimum: 0, maximum: 1 },
            maneuver: { enum: GUIDANCE_MANEUVERS },
            road: {
              anyOf: [{ type: 'string', maxLength: 80 }, { type: 'null' }],
            },
          },
        },
      },
    },
  },
} as const;

const NO_TICKS: TickReport = {
  evaluated: 0,
  queued: 0,
  delivered: 0,
  failed: 0,
  dropped: 0,
};

const add = (a: TickReport, b: TickReport): TickReport => ({
  evaluated: a.evaluated + b.evaluated,
  queued: a.queued + b.queued,
  delivered: a.delivered + b.delivered,
  failed: a.failed + b.failed,
  dropped: a.dropped + b.dropped,
});

/**
 * Builds the fixture server. Beside the real API (with the device and trip
 * routes, wired as serve.ts wires them) it has these, all JSON:
 *
 * - GET  /fixture/state    the clock, the traffic and every trip's state
 * - POST /fixture/clock    { now } or { advanceMinutes }, forward only. With
 *                          "tick": true a tick runs at every minute passed,
 *                          as on a server that stays awake; without it the
 *                          clock jumps, as when a server slept.
 * - POST /fixture/traffic  { driveMinutes }: the typical drive, from now on
 * - POST /fixture/live     { available, extraMinutes? }: live conditions
 * - POST /fixture/congestion { zones: [{ startFraction, endFraction,
 *                          severity, delayMinutes?, roadName? }] }: the
 *                          congested stretches of every route, as shares of
 *                          its length. They replace the ones before; an
 *                          empty list clears them.
 * - POST /fixture/guidance { steps: [{ atFraction, maneuver, road }] }: the
 *                          made-up turn-by-turn steps of every route, at
 *                          shares of its length. They replace the ones
 *                          before; an empty list restores the default, a
 *                          depart at the start and an arrive at the end.
 * - POST /fixture/tick     one monitoring tick, answering its report
 * - GET  /fixture/pushes   every alert "sent" so far
 *
 * A route carries congestion only while live conditions are available: the
 * zones given, or none, which reads as confirmed clear. With live conditions
 * unavailable its congestion is null, which reads as unknown. It is always
 * labelled 'fixture'. Every route carries guidance, labelled 'fixture',
 * whatever the live conditions: directions are not traffic.
 *
 * The clock starts at the given time (the real time, to the minute, unless
 * told) and only moves when told to. Nothing ticks by itself. Refuses to be
 * built when NODE_ENV is "production".
 */
export async function buildFixture(
  options: {
    now?: Date;
    log?: (line: string) => void;
    env?: Record<string, string | undefined>;
  } = {},
): Promise<Fixture> {
  if ((options.env ?? process.env).NODE_ENV === 'production') {
    throw new Error(
      'The fixture server serves made-up data and must not run in production.',
    );
  }
  const db: Database = await createPgliteDatabase();
  await runMigrations(db);

  let clock =
    options.now ?? new Date(Math.floor(Date.now() / MINUTE_MS) * MINUTE_MS);
  const now = (): Date => clock;
  const traffic = { driveMinutes: FIXTURE_DRIVE_MINUTES };
  const live = { available: false, extraMinutes: 0 };
  // With live conditions on, the typical drive stands in for no traffic and
  // the live delay comes on top. Labelled 'fixture', never live data.
  const fixtureTraffic = (): TrafficReading | null =>
    live.available
      ? trafficReading(
          traffic.driveMinutes + live.extraMinutes,
          traffic.driveMinutes,
          now(),
          'fixture',
        )
      : null;
  const congestion: { zones: FixtureCongestionZone[] } = { zones: [] };
  // Read at the fixture's time, like the traffic level, and only while live
  // conditions are on. The zones go through the same rules as real ones, so
  // what leaves is sorted and never overlaps, whatever was asked for.
  const fixtureCongestion = (points: LatLng[]): RouteCongestion | null => {
    const offsets = pathOffsets(points);
    const lengthMeters = offsets[offsets.length - 1];
    if (!live.available || !(lengthMeters > 0)) {
      return null;
    }
    return {
      checkedAt: now().toISOString(),
      source: 'fixture',
      lengthMeters,
      zones: resolveZones(
        congestion.zones.map(zone => {
          const startMeters = zone.startFraction * lengthMeters;
          const endMeters = zone.endFraction * lengthMeters;
          return {
            id: zoneId('jam', startMeters, endMeters),
            startMeters,
            endMeters,
            severity: zone.severity,
            delaySeconds:
              zone.delayMinutes === undefined ? null : zone.delayMinutes * 60,
            roadName: zone.roadName ?? null,
            direction: compassDirection(
              pointAtOffset(points, offsets, startMeters),
              pointAtOffset(points, offsets, endMeters),
            ),
            kind: 'jam' as const,
          };
        }),
      ),
      roads: [],
    };
  };

  // Made-up directions; none set means a depart and an arrive.
  const guidance: { steps: FixtureGuidanceStep[] } = { steps: [] };
  const fixtureGuidance = (points: LatLng[]): RouteGuidance | null => {
    const lengthMeters = pathOffsets(points)[points.length - 1];
    const steps: FixtureGuidanceStep[] =
      guidance.steps.length > 0
        ? guidance.steps
        : [
            { atFraction: 0, maneuver: 'depart', road: null },
            { atFraction: 1, maneuver: 'arrive', road: null },
          ];
    return guidanceOn(
      points,
      'fixture',
      steps.map(step => ({
        atMeters: step.atFraction * lengthMeters,
        maneuver: step.maneuver,
        road: step.road,
      })),
    );
  };

  const providers: PredictionProviders = {
    baseline: new FakeBaselineProvider(
      () => traffic.driveMinutes,
      100,
      undefined,
      'fixture',
    ),
    live: {
      getAdjustment: async () =>
        live.available
          ? {
              available: true,
              extraMinutes: live.extraMinutes,
              incidents: [],
              traffic: fixtureTraffic(),
            }
          : liveUnavailable(),
    },
  };
  const push = new RecordingPushSender(now);
  const { monitor, trips } = wireMonitoring({
    db,
    providers,
    push,
    // The fixture is its own scheduler: it reports a monitor that can be
    // counted on, so the app shows what it shows when all is well.
    enabled: true,
    alwaysOn: true,
    now,
    log: options.log,
  });
  const app = buildServer({
    providers,
    // Known names such as "sac state" resolve; nothing is looked up online.
    places: new CompositePlaceSearch([]),
    paths: new FixturePathProvider(
      fixtureTraffic,
      fixtureCongestion,
      fixtureGuidance,
    ),
    now,
    trips,
    // The fixture's clock stands still until it is told to move, so an
    // hourly limit would never start a new hour.
    tripSyncsPerHour: Infinity,
    // Simulated data costs no TomTom quota, and UI tests send bursts that the
    // limits per address would turn away.
    limits: false,
  });

  const tick = (): Promise<TickReport> => monitor.tick();

  const state = async (): Promise<FixtureState> => {
    const stored = await db.query<{
      id: string;
      client_id: string;
      status: string;
      phase: string;
      arrive_by: number;
      depart_at: number | null;
      next_check_at: number | null;
      heads_up_state: string;
      leave_sent_at: number | null;
      late_sent_at: number | null;
      update_count: number;
    }>(
      `SELECT id, client_id, status, phase, ${epochMs('arrive_by')},
              ${epochMs('depart_at')}, ${epochMs('next_check_at')},
              heads_up_state, ${epochMs('leave_sent_at')},
              ${epochMs('late_sent_at')}, update_count
         FROM trips ORDER BY trips.arrive_by, client_id`,
    );
    const alerts = await db.query<{
      trip_id: string;
      kind: string;
      status: string;
      last_error: string | null;
    }>(
      `SELECT trip_id, kind, status, last_error
         FROM trip_notifications ORDER BY created_at, id`,
    );
    return {
      now: clock.toISOString(),
      driveMinutes: traffic.driveMinutes,
      live: { ...live },
      congestion: { zones: congestion.zones.map(zone => ({ ...zone })) },
      pushes: push.pushes.length,
      trips: stored.rows.map(row => ({
        id: row.client_id,
        status: row.status,
        phase: row.phase,
        arriveBy: new Date(Math.round(row.arrive_by)).toISOString(),
        departAt: iso(row.depart_at),
        nextCheckAt: iso(row.next_check_at),
        headsUpState: row.heads_up_state,
        leaveSentAt: iso(row.leave_sent_at),
        lateSentAt: iso(row.late_sent_at),
        updateCount: row.update_count,
        alerts: alerts.rows
          .filter(alert => alert.trip_id === row.id)
          .map(alert => ({
            kind: alert.kind,
            status: alert.status,
            reason: alert.last_error,
          })),
      })),
    };
  };

  app.get('/fixture/state', async () => state());

  app.post<{ Body: { now?: string; advanceMinutes?: number; tick?: boolean } }>(
    '/fixture/clock',
    { schema: clockSchema },
    async request => {
      const { now: wanted, advanceMinutes, tick: ticking } = request.body;
      if ((wanted === undefined) === (advanceMinutes === undefined)) {
        throw new BadRequestError('Give either now or advanceMinutes.');
      }
      const target =
        wanted !== undefined
          ? new Date(wanted)
          : new Date(clock.getTime() + (advanceMinutes as number) * MINUTE_MS);
      if (target.getTime() < clock.getTime()) {
        throw new BadRequestError('The fixture clock only moves forward.');
      }
      if (!ticking) {
        clock = target;
        return { now: clock.toISOString(), ticks: 0, report: NO_TICKS };
      }
      if (target.getTime() - clock.getTime() > MAX_TICKED_MINUTES * MINUTE_MS) {
        throw new BadRequestError(
          `With tick, the clock moves at most ${MAX_TICKED_MINUTES} minutes at a time.`,
        );
      }
      // A tick at every whole minute on the way, and one on arrival.
      let report = NO_TICKS;
      let ticks = 0;
      const firstMinute =
        Math.floor(clock.getTime() / MINUTE_MS) * MINUTE_MS + MINUTE_MS;
      for (let at = firstMinute; at < target.getTime(); at += MINUTE_MS) {
        clock = new Date(at);
        report = add(report, await tick());
        ticks += 1;
      }
      clock = target;
      report = add(report, await tick());
      ticks += 1;
      return { now: clock.toISOString(), ticks, report };
    },
  );

  app.post<{ Body: { driveMinutes: number } }>(
    '/fixture/traffic',
    { schema: trafficSchema },
    async request => {
      traffic.driveMinutes = request.body.driveMinutes;
      return { driveMinutes: traffic.driveMinutes };
    },
  );

  app.post<{ Body: { available: boolean; extraMinutes?: number } }>(
    '/fixture/live',
    { schema: liveSchema },
    async request => {
      live.available = request.body.available;
      live.extraMinutes = request.body.available
        ? request.body.extraMinutes ?? 0
        : 0;
      return { live: { ...live } };
    },
  );

  app.post<{ Body: { zones: FixtureCongestionZone[] } }>(
    '/fixture/congestion',
    { schema: congestionSchema },
    async request => {
      const { zones } = request.body;
      if (zones.some(zone => zone.startFraction >= zone.endFraction)) {
        throw new BadRequestError('A zone must end after it starts.');
      }
      congestion.zones = zones.map(zone => ({
        startFraction: zone.startFraction,
        endFraction: zone.endFraction,
        severity: zone.severity,
        ...(zone.delayMinutes === undefined
          ? {}
          : { delayMinutes: zone.delayMinutes }),
        ...(zone.roadName === undefined ? {} : { roadName: zone.roadName }),
      }));
      return {
        congestion: { zones: congestion.zones.map(zone => ({ ...zone })) },
      };
    },
  );

  app.post<{ Body: { steps: FixtureGuidanceStep[] } }>(
    '/fixture/guidance',
    { schema: guidanceSchema },
    async request => {
      // Sorted by where they are; steps at the same place keep their order.
      guidance.steps = request.body.steps
        .map(step => ({
          atFraction: step.atFraction,
          maneuver: step.maneuver,
          road: roadLabel(step.road),
        }))
        .sort((a, b) => a.atFraction - b.atFraction);
      return {
        guidance: { steps: guidance.steps.map(step => ({ ...step })) },
      };
    },
  );

  app.post('/fixture/tick', async () => tick());

  app.get('/fixture/pushes', async () => ({ pushes: push.pushes }));

  return {
    app,
    now,
    tick,
    pushes: () => [...push.pushes],
    state,
    async close() {
      await app.close();
      await db.close();
    },
  };
}
