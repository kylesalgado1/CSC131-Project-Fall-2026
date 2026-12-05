// Runs with Node's built-in test runner (`npm test` in backend/), not Jest:
// Fastify depends on an ES-module-only package that Jest cannot load.
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import {
  buildServer,
  MAX_ROUTE_POINTS,
  sampleIndices,
  samplePath,
} from '../server';
import {
  CongestionZone,
  MinorStretch,
  pathOffsets,
  RouteCongestion,
} from '../../prediction/congestion';
import { FallbackPathProvider } from '../../prediction/providers/fallback';
import { TomTomClient } from '../../prediction/providers/routing/tomtom';
import { TomTomTraffic } from '../../prediction/providers/routing/tomtomTraffic';
import { NoLiveConditions } from '../../prediction/providers/live';
import {
  FakeBaselineProvider,
  FakeLiveProvider,
} from '../../prediction/providers/fake';
import { BaselineProvider } from '../../prediction/providers/baseline';
import { NoBaselineCoverageError } from '../../prediction/providers/pems/provider';
import {
  RoutePath,
  RoutePathProvider,
  RoutingError,
} from '../../prediction/providers/routing/types';
import { LatLng, Route } from '../../prediction/types';
import { Place, PlaceSearch, SearchError } from '../../places/types';

const NOW = new Date('2026-10-21T15:00:00Z');
const trip = {
  origin: { lat: 38.2383, lng: -122.0402 },
  destination: { lat: 38.5593, lng: -121.4237 },
};

// Congested for the first hour, then 35 minutes.
const clearing = new FakeBaselineProvider(departAt => {
  const offset = (departAt.getTime() - NOW.getTime()) / 60_000;
  return offset < 60 ? 70 - offset / 2 : 35;
});

const serverWith = (baseline: BaselineProvider = clearing) =>
  buildServer({
    providers: { baseline, live: new NoLiveConditions() },
    now: () => NOW,
  });

const post = (app: ReturnType<typeof serverWith>, payload: unknown) =>
  app.inject({ method: 'POST', url: '/verdict', payload: payload as object });

describe('GET /health', () => {
  it('reports ok', async () => {
    const res = await serverWith().inject({ method: 'GET', url: '/health' });
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.json(), { status: 'ok' });
  });
});

describe('POST /verdict', () => {
  it('still returns a whole-minute recommendation when optional feeds never respond', async () => {
    const app = buildServer({
      providers: {
        baseline: clearing,
        live: { getAdjustment: () => new Promise(() => {}) },
        weather: { getHourly: () => new Promise(() => {}) },
      },
      now: () => NOW,
    });
    try {
      const res = await post(app, trip);
      assert.equal(res.statusCode, 200);
      const { verdict } = res.json();
      assert.equal(verdict.action, 'wait');
      assert.equal(verdict.waitMinutes, 60);
      assert.equal(verdict.confidence, 'Medium');
      assert.equal(
        Date.parse(verdict.recommended.departAt) -
          Date.parse(verdict.generatedAt),
        verdict.waitMinutes * 60_000,
      );
    } finally {
      await app.close();
    }
  });

  it('returns the verdict and the slots behind it', async () => {
    const res = await post(serverWith(), {
      ...trip,
      preferences: { goal: 'minimize_time' },
    });
    assert.equal(res.statusCode, 200);
    const body = res.json();
    assert.equal(body.verdict.action, 'wait');
    assert.equal(body.verdict.waitMinutes, 60);
    assert.equal(body.verdict.minutesSaved, 35);
    assert.equal(body.slots.length, 13);
  });

  it('sends dates as ISO strings and uses the server clock', async () => {
    const body = (await post(serverWith(), trip)).json();
    assert.equal(body.verdict.generatedAt, NOW.toISOString());
    assert.equal(body.verdict.leaveNow.departAt, NOW.toISOString());
    assert.equal(body.slots[1].departAt, '2026-10-21T15:15:00.000Z');
  });

  it('defaults to the least-driving goal', async () => {
    const implicit = (await post(serverWith(), trip)).json();
    const explicit = (
      await post(serverWith(), {
        ...trip,
        preferences: { goal: 'minimize_time' },
      })
    ).json();
    assert.deepEqual(implicit, explicit);
  });

  describe('the goal follows from whether there is a deadline', () => {
    // A 35 minute drive all day, so only the goal decides when to leave.
    const flat = new FakeBaselineProvider(() => 35);
    const inTwoHours = new Date(NOW.getTime() + 2 * 60 * 60_000).toISOString();

    it('plans to arrive just in time when there is one', async () => {
      const body = (
        await post(serverWith(flat), { ...trip, arriveBy: inTwoHours })
      ).json();
      assert.equal(body.verdict.action, 'leave_later');
      assert.ok(body.verdict.waitMinutes > 60);
      assert.ok(body.verdict.deadline.marginMinutes >= 10);
    });

    it('limits a just-in-time plan to the selected maximum wait', async () => {
      const response = await post(serverWith(flat), {
        ...trip,
        arriveBy: inTwoHours,
        preferences: { maxWaitMinutes: 15 },
      });
      assert.equal(response.statusCode, 200);
      assert.equal(response.json().verdict.waitMinutes, 15);
    });

    it('waits only for clearing traffic when there is not', async () => {
      const body = (await post(serverWith(flat), trip)).json();
      assert.equal(body.verdict.action, 'leave_now');
    });

    it('still lets a client ask for least driving with a deadline', async () => {
      const body = (
        await post(serverWith(flat), {
          ...trip,
          arriveBy: inTwoHours,
          preferences: { goal: 'minimize_time' },
        })
      ).json();
      assert.notEqual(body.verdict.action, 'leave_later');
    });
  });

  it('accepts Balance with the chosen minimum savings', async () => {
    const flat = new FakeBaselineProvider(() => 35);
    const response = await post(serverWith(flat), {
      ...trip,
      arriveBy: new Date(NOW.getTime() + 2 * 60 * 60_000).toISOString(),
      preferences: { goal: 'balance', minSavingsMinutes: 15 },
    });
    assert.equal(response.statusCode, 200);
    assert.equal(response.json().verdict.action, 'leave_now');
  });

  it('ignores a client-supplied clock', async () => {
    const body = (
      await post(serverWith(), { ...trip, now: '2020-01-01T00:00:00Z' })
    ).json();
    assert.equal(body.verdict.generatedAt, NOW.toISOString());
  });

  it('honors a maximum wait', async () => {
    const body = (
      await post(serverWith(), {
        ...trip,
        preferences: { goal: 'minimize_time', maxWaitMinutes: 30 },
      })
    ).json();
    assert.ok(body.verdict.waitMinutes <= 30);
  });

  it('honors an arrival deadline', async () => {
    // Leaving now takes 70 minutes, arriving 16:10Z. A 15:30Z deadline cannot
    // be met by any departure.
    const body = (
      await post(serverWith(), { ...trip, arriveBy: '2026-10-21T15:30:00Z' })
    ).json();
    assert.equal(body.verdict.action, 'leave_now');
    assert.equal(body.verdict.lateByMinutes, 40);
    assert.equal(
      body.verdict.reason,
      'Leave now, you may be late by about 40 minutes.',
    );
  });

  it('plans a departure for a far-off deadline', async () => {
    const deadline = new Date(NOW.getTime() + 5 * 60 * 60_000).toISOString();
    const body = (
      await post(serverWith(), { ...trip, arriveBy: deadline })
    ).json();
    assert.equal(body.verdict.action, 'leave_later');
    assert.ok(body.verdict.waitMinutes > 180);
    assert.ok(
      Date.parse(body.verdict.recommended.arriveAt) <= Date.parse(deadline),
    );
    assert.equal(body.verdict.deadline.arriveBy, deadline);
    assert.ok(body.slots.length > 13, 'the forecast reaches the deadline');
  });

  it('honors a leave-by time', async () => {
    // Without it, waiting 60 minutes saves the most.
    const limit = new Date(NOW.getTime() + 30 * 60_000).toISOString();
    const body = (
      await post(serverWith(), {
        ...trip,
        leaveBy: limit,
        preferences: { goal: 'minimize_time' },
      })
    ).json();
    assert.equal(body.verdict.action, 'wait');
    assert.ok(body.verdict.waitMinutes <= 30);
  });

  it('answers leave now when the leave-by time has passed', async () => {
    const past = new Date(NOW.getTime() - 60_000).toISOString();
    const body = (
      await post(serverWith(), {
        ...trip,
        leaveBy: past,
        preferences: { goal: 'minimize_time' },
      })
    ).json();
    assert.equal(body.verdict.action, 'leave_now');
  });

  it('starts the forecast at a leave-after time', async () => {
    const after = new Date(NOW.getTime() + 2 * 60 * 60_000).toISOString();
    const body = (
      await post(serverWith(), { ...trip, leaveAfter: after })
    ).json();
    assert.equal(body.slots[0].departAt, after);
    assert.equal(body.verdict.leaveNow.departAt, after);
  });

  it('ignores a leave-after time that has passed', async () => {
    const past = new Date(NOW.getTime() - 60_000).toISOString();
    const body = (
      await post(serverWith(), { ...trip, leaveAfter: past })
    ).json();
    assert.equal(body.slots[0].departAt, NOW.toISOString());
  });

  describe('where the figures came from', () => {
    it('is unknown, with no live data, for providers that do not say', async () => {
      const body = (await post(serverWith(), trip)).json();
      assert.deepEqual(body.source, {
        baseline: 'unknown',
        fallback: false,
        live: false,
      });
    });

    it('names the source a provider gives', async () => {
      const fixture = new FakeBaselineProvider(
        () => 35,
        100,
        undefined,
        'fixture',
      );
      const body = (await post(serverWith(fixture), trip)).json();
      assert.equal(body.source.baseline, 'fixture');
      assert.equal(body.source.fallback, false);
    });

    it('says when a fallback answered and when live data was used', async () => {
      const fromFallback: BaselineProvider = {
        getBaseline: async () => ({
          minutes: 35,
          sampleCount: 100,
          source: 'pems',
          fallback: true,
        }),
      };
      const app = buildServer({
        providers: {
          baseline: fromFallback,
          live: new FakeLiveProvider({
            available: true,
            extraMinutes: 0,
            incidents: [],
          }),
        },
        now: () => NOW,
      });
      assert.deepEqual((await post(app, trip)).json().source, {
        baseline: 'pems',
        fallback: true,
        live: true,
      });
    });
  });

  describe('the traffic level', () => {
    it('is null with no live data', async () => {
      const body = (await post(serverWith(), trip)).json();
      assert.ok('traffic' in body);
      assert.equal(body.traffic, null);
    });

    it('is null when the live feed gives none', async () => {
      const app = buildServer({
        providers: {
          baseline: clearing,
          live: new FakeLiveProvider({
            available: true,
            extraMinutes: 5,
            incidents: [],
          }),
        },
        now: () => NOW,
      });
      assert.equal((await post(app, trip)).json().traffic, null);
    });

    it("is the live feed's reading when it has one", async () => {
      const traffic = {
        level: 'moderate' as const,
        liveMinutes: 60,
        freeFlowMinutes: 48,
        checkedAt: '2026-10-21T14:58:00.000Z',
        source: 'tomtom' as const,
      };
      const app = buildServer({
        providers: {
          baseline: clearing,
          live: new FakeLiveProvider({
            available: true,
            extraMinutes: 5,
            incidents: [],
            traffic,
          }),
        },
        now: () => NOW,
      });
      assert.deepEqual((await post(app, trip)).json().traffic, traffic);
    });
  });

  describe('validation', () => {
    const cases: Array<[string, unknown]> = [
      ['a missing destination', { origin: trip.origin }],
      ['a latitude out of range', { ...trip, origin: { lat: 91, lng: 0 } }],
      ['a longitude out of range', { ...trip, origin: { lat: 0, lng: 181 } }],
      ['a point missing a coordinate', { ...trip, origin: { lat: 38 } }],
      ['an unknown goal', { ...trip, preferences: { goal: 'fastest' } }],
      [
        'a maximum wait under 15 minutes',
        { ...trip, preferences: { maxWaitMinutes: 10 } },
      ],
      [
        'a maximum wait over 3 hours',
        { ...trip, preferences: { maxWaitMinutes: 240 } },
      ],
      [
        'a negative minimum saving',
        { ...trip, preferences: { minSavingsMinutes: -1 } },
      ],
      ['a malformed deadline', { ...trip, arriveBy: 'tomorrow' }],
      ['a malformed leave-by time', { ...trip, leaveBy: 'soon' }],
      ['a malformed leave-after time', { ...trip, leaveAfter: 'later' }],
    ];
    for (const [name, payload] of cases) {
      it(`rejects ${name}`, async () => {
        const res = await post(serverWith(), payload);
        assert.equal(res.statusCode, 400);
        assert.equal(res.json().error, 'bad_request');
      });
    }
  });

  describe('failures', () => {
    const failing = (error: Error): BaselineProvider => ({
      getBaseline: async () => {
        throw error;
      },
    });

    it('says when there is no data for the route', async () => {
      const res = await post(
        serverWith(failing(new NoBaselineCoverageError())),
        trip,
      );
      assert.equal(res.statusCode, 422);
      assert.equal(res.json().error, 'no_coverage');
    });

    it('says when routing is unavailable', async () => {
      const res = await post(
        serverWith(failing(new RoutingError('OSRM request failed: HTTP 503'))),
        trip,
      );
      assert.equal(res.statusCode, 502);
      assert.equal(res.json().error, 'routing_unavailable');
      assert.ok(!res.body.includes('OSRM'));
    });

    it('hides the details of an unexpected error', async () => {
      const res = await post(
        serverWith(failing(new Error('connection to db.secret-host failed'))),
        trip,
      );
      assert.equal(res.statusCode, 500);
      assert.equal(res.json().error, 'internal');
      assert.ok(!res.body.includes('secret-host'));
    });
  });
});

describe('GET /places', () => {
  const place: Place = {
    id: 'a',
    name: 'California State University, Sacramento',
    address: '6000 J Street, Sacramento, CA 95819',
    lat: 38.56,
    lng: -121.42,
  };
  const asked: Array<[string, unknown]> = [];
  const places: PlaceSearch = {
    search: async (query, near) => {
      asked.push([query, near]);
      return [place];
    },
  };
  const withPlaces = (search?: PlaceSearch) =>
    buildServer({
      providers: { baseline: clearing, live: new NoLiveConditions() },
      places: search,
      now: () => NOW,
    });
  const get = (app: ReturnType<typeof withPlaces>, url: string) =>
    app.inject({ method: 'GET', url });

  it('returns matching places', async () => {
    const res = await get(withPlaces(places), '/places?q=sac%20state');
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.json(), { places: [place] });
  });

  it('passes the text and the location hint on', async () => {
    asked.length = 0;
    await get(withPlaces(places), '/places?q=raleys&lat=38.2383&lng=-122.0402');
    assert.deepEqual(asked, [['raleys', { lat: 38.2383, lng: -122.0402 }]]);
    asked.length = 0;
    await get(withPlaces(places), '/places?q=raleys');
    assert.deepEqual(asked, [['raleys', undefined]]);
  });

  for (const [name, url] of [
    ['no text', '/places'],
    ['one character', '/places?q=s'],
    ['text that is too long', `/places?q=${'a'.repeat(101)}`],
    ['a latitude without a longitude', '/places?q=sac&lat=38'],
    ['a longitude without a latitude', '/places?q=sac&lng=-121'],
    ['a latitude out of range', '/places?q=sac&lat=91&lng=0'],
  ]) {
    it(`rejects ${name}`, async () => {
      const res = await get(withPlaces(places), url);
      assert.equal(res.statusCode, 400);
    });
  }

  it('ignores a parameter it does not know, so callers cannot ask for more', async () => {
    const res = await get(withPlaces(places), '/places?q=sac&limit=50');
    assert.equal(res.statusCode, 200);
    assert.equal(res.json().places.length, 1);
  });

  it('says so when place search is not set up', async () => {
    const res = await get(withPlaces(undefined), '/places?q=sac');
    assert.equal(res.statusCode, 503);
    assert.equal(res.json().error, 'search_unavailable');
  });

  it('hides the details when the search service fails', async () => {
    const failing: PlaceSearch = {
      search: async () => {
        throw new SearchError('TomTom request failed: HTTP 503');
      },
    };
    const res = await get(withPlaces(failing), '/places?q=sac');
    assert.equal(res.statusCode, 502);
    assert.equal(res.json().error, 'search_unavailable');
    assert.ok(!res.body.includes('TomTom'));
  });
});

describe('POST /route', () => {
  /** Points in a straight line from the trip's start to its destination. */
  const straight = (count: number): LatLng[] =>
    Array.from({ length: count }, (_, i) => ({
      lat:
        trip.origin.lat +
        ((trip.destination.lat - trip.origin.lat) * i) / (count - 1),
      lng:
        trip.origin.lng +
        ((trip.destination.lng - trip.origin.lng) * i) / (count - 1),
    }));
  const serving = (path: RoutePath): RoutePathProvider => ({
    getPath: async () => path,
  });
  const withPaths = (paths?: RoutePathProvider) =>
    buildServer({
      providers: { baseline: clearing, live: new NoLiveConditions() },
      paths,
      now: () => NOW,
    });
  const ask = (app: ReturnType<typeof withPaths>, payload: unknown = trip) =>
    app.inject({ method: 'POST', url: '/route', payload: payload as object });

  it('returns the path, its length and where it came from', async () => {
    const points = straight(5);
    const res = await ask(
      withPaths(
        serving({
          points,
          distanceMiles: 41.5,
          freeFlowMinutes: 48,
          source: 'tomtom',
        }),
      ),
    );
    assert.equal(res.statusCode, 200);
    // The no-traffic time is not part of the answer.
    assert.deepEqual(res.json(), {
      points,
      distanceMiles: 41.5,
      source: 'tomtom',
      fallback: false,
      traffic: null,
      congestion: null,
      guidance: null,
    });
  });

  it('sends the traffic level the service read with the path', async () => {
    const traffic = {
      level: 'heavy' as const,
      liveMinutes: 75,
      freeFlowMinutes: 48,
      checkedAt: NOW.toISOString(),
      source: 'tomtom' as const,
    };
    const body = (
      await ask(
        withPaths(
          serving({
            points: straight(3),
            distanceMiles: 41.5,
            source: 'tomtom',
            traffic,
          }),
        ),
      )
    ).json();
    assert.deepEqual(body.traffic, traffic);
  });

  it('sends a null traffic level when the service read none', async () => {
    for (const traffic of [undefined, null]) {
      const body = (
        await ask(
          withPaths(
            serving({
              points: straight(3),
              distanceMiles: 40,
              source: 'osrm',
              fallback: true,
              traffic,
            }),
          ),
        )
      ).json();
      assert.ok('traffic' in body);
      assert.equal(body.traffic, null);
    }
  });

  it('asks for the trip it was given', async () => {
    const asked: Route[] = [];
    const paths: RoutePathProvider = {
      getPath: async route => {
        asked.push(route);
        return { points: straight(2), distanceMiles: 41.5 };
      },
    };
    await ask(withPaths(paths));
    assert.deepEqual(asked, [trip]);
  });

  it('says when the fallback service drew the path', async () => {
    const body = (
      await ask(
        withPaths(
          serving({
            points: straight(3),
            distanceMiles: 40,
            source: 'osrm',
            fallback: true,
          }),
        ),
      )
    ).json();
    assert.equal(body.source, 'osrm');
    assert.equal(body.fallback, true);
  });

  it('calls the source unknown when the service does not say', async () => {
    const body = (
      await ask(withPaths(serving({ points: straight(3), distanceMiles: 40 })))
    ).json();
    assert.equal(body.source, 'unknown');
    assert.equal(body.fallback, false);
  });

  it('sends only coordinates for each point', async () => {
    const tagged = straight(3).map((p, i) => ({ ...p, name: `stop ${i}` }));
    const body = (
      await ask(withPaths(serving({ points: tagged, distanceMiles: 40 })))
    ).json();
    assert.deepEqual(body.points, straight(3));
  });

  it('thins a long path to 400 points, keeping both ends', async () => {
    const points = straight(2500);
    const body = (
      await ask(withPaths(serving({ points, distanceMiles: 41.5 })))
    ).json();
    assert.equal(body.points.length, 400);
    assert.deepEqual(body.points[0], points[0]);
    assert.deepEqual(body.points[399], points[2499]);
    // Still in driving order: the line runs north, so latitude only grows.
    const lats: number[] = body.points.map((p: LatLng) => p.lat);
    assert.ok(lats.every((lat, i) => i === 0 || lat > lats[i - 1]));
  });

  it('sends a path of 400 points or fewer whole', async () => {
    const points = straight(400);
    const body = (
      await ask(withPaths(serving({ points, distanceMiles: 41.5 })))
    ).json();
    assert.deepEqual(body.points, points);
  });

  it('ignores a property it does not know, such as a deadline', async () => {
    const res = await ask(
      withPaths(serving({ points: straight(2), distanceMiles: 41.5 })),
      { ...trip, arriveBy: '2026-10-21T17:00:00Z' },
    );
    assert.equal(res.statusCode, 200);
  });

  it('says so when route geometry is not set up', async () => {
    const res = await ask(withPaths(undefined));
    assert.equal(res.statusCode, 503);
    assert.deepEqual(res.json(), {
      error: 'route_unavailable',
      message: 'Route geometry is not set up on this server.',
    });
  });

  it('says when routing is unavailable', async () => {
    const failing: RoutePathProvider = {
      getPath: async () => {
        throw new RoutingError('TomTom request failed: HTTP 503');
      },
    };
    const res = await ask(withPaths(failing));
    assert.equal(res.statusCode, 502);
    assert.equal(res.json().error, 'routing_unavailable');
    assert.ok(!res.body.includes('TomTom'));
  });

  it('treats a path with no line to draw as a routing failure', async () => {
    for (const points of [[], straight(2).slice(0, 1)]) {
      const res = await ask(withPaths(serving({ points, distanceMiles: 0 })));
      assert.equal(res.statusCode, 502);
      assert.equal(res.json().error, 'routing_unavailable');
    }
  });

  it('hides the details of an unexpected error', async () => {
    const broken: RoutePathProvider = {
      getPath: async () => {
        throw new Error('connect to router.secret-host failed');
      },
    };
    const res = await ask(withPaths(broken));
    assert.equal(res.statusCode, 500);
    assert.equal(res.json().error, 'internal');
    assert.ok(!res.body.includes('secret-host'));
  });

  describe('the congestion on the route', () => {
    /** Congestion as a provider attaches it: measured along its full path. */
    const congestionOn = (
      points: LatLng[],
      zones: CongestionZone[] = [],
      roads: RouteCongestion['roads'] = [],
      minorStretches: MinorStretch[] = [],
    ): RouteCongestion => ({
      checkedAt: NOW.toISOString(),
      source: 'tomtom',
      lengthMeters: pathOffsets(points)[points.length - 1],
      zones,
      roads,
      minorStretches,
    });
    const zone = (
      id: string,
      startMeters: number,
      endMeters: number,
      severity: CongestionZone['severity'],
    ): CongestionZone => ({
      id,
      startMeters,
      endMeters,
      severity,
      delaySeconds: severity === 'heavy' ? 1080 : 360,
      roadName: severity === 'heavy' ? 'I-80 East' : 'US-50 East',
      direction: 'east',
      kind: 'jam',
    });
    const near = (actual: number, expected: number, within: number) =>
      assert.ok(
        Math.abs(actual - expected) <= within,
        `${actual} is not within ${within} of ${expected}`,
      );

    it('sends the zones and roads the service read with the path', async () => {
      const points = straight(5);
      const offsets = pathOffsets(points);
      const congestion = congestionOn(
        points,
        [
          zone('TTL-42', offsets[1], offsets[2], 'moderate'),
          zone('jam-48000-64000', offsets[3], offsets[4], 'heavy'),
        ],
        [
          { startMeters: 0, endMeters: offsets[2], name: 'US-50 East' },
          { startMeters: offsets[2], endMeters: offsets[4], name: 'I-80 East' },
        ],
      );
      const res = await ask(
        withPaths(
          serving({
            points,
            distanceMiles: 41.5,
            source: 'tomtom',
            congestion,
          }),
        ),
      );
      assert.equal(res.statusCode, 200);
      // Every point was sent, so every offset stands as the service gave it.
      assert.deepEqual(res.json(), {
        points,
        distanceMiles: 41.5,
        source: 'tomtom',
        fallback: false,
        traffic: null,
        congestion: {
          checkedAt: NOW.toISOString(),
          source: 'tomtom',
          lengthMeters: offsets[4],
          zones: [
            {
              id: 'TTL-42',
              startMeters: offsets[1],
              endMeters: offsets[2],
              severity: 'moderate',
              delaySeconds: 360,
              roadName: 'US-50 East',
              direction: 'east',
              kind: 'jam',
            },
            {
              id: 'jam-48000-64000',
              startMeters: offsets[3],
              endMeters: offsets[4],
              severity: 'heavy',
              delaySeconds: 1080,
              roadName: 'I-80 East',
              direction: 'east',
              kind: 'jam',
            },
          ],
          roads: [
            { startMeters: 0, endMeters: offsets[2], name: 'US-50 East' },
            {
              startMeters: offsets[2],
              endMeters: offsets[4],
              name: 'I-80 East',
            },
          ],
          minorStretches: [],
          // No traffic level was read, so nothing to set the zones against.
          unmarkedDelaySeconds: null,
          unmarkedLevel: null,
        },
        guidance: null,
      });
      assert.ok(offsets[4] > 60_000);
    });

    it('sends what is not known as null: no delay, no road name, no direction', async () => {
      const points = straight(3);
      const offsets = pathOffsets(points);
      const body = (
        await ask(
          withPaths(
            serving({
              points,
              distanceMiles: 40,
              source: 'tomtom',
              congestion: congestionOn(points, [
                {
                  id: 'closure-0-32000',
                  startMeters: 0,
                  endMeters: offsets[1],
                  severity: 'heavy',
                  delaySeconds: null,
                  roadName: null,
                  direction: null,
                  kind: 'closure',
                },
              ]),
            }),
          ),
        )
      ).json();
      assert.deepEqual(body.congestion.zones, [
        {
          id: 'closure-0-32000',
          startMeters: 0,
          endMeters: offsets[1],
          severity: 'heavy',
          delaySeconds: null,
          roadName: null,
          direction: null,
          kind: 'closure',
        },
      ]);
    });

    it('says a route is confirmed clear with an empty list, never with null', async () => {
      const points = straight(3);
      const body = (
        await ask(
          withPaths(
            serving({
              points,
              distanceMiles: 40,
              source: 'tomtom',
              congestion: congestionOn(points),
            }),
          ),
        )
      ).json();
      assert.deepEqual(body.congestion, {
        checkedAt: NOW.toISOString(),
        source: 'tomtom',
        lengthMeters: pathOffsets(points)[2],
        zones: [],
        roads: [],
        minorStretches: [],
        unmarkedDelaySeconds: null,
        unmarkedLevel: null,
      });
    });

    it('sends null, which is unknown, when the service read none', async () => {
      const unknown: Array<[string, RoutePath]> = [
        [
          'a provider that does not have the member',
          { points: straight(3), distanceMiles: 40, source: 'tomtom' },
        ],
        [
          'a provider that says null',
          {
            points: straight(3),
            distanceMiles: 40,
            source: 'tomtom',
            congestion: null,
          },
        ],
        [
          'a route from OSRM',
          {
            points: straight(3),
            distanceMiles: 40,
            source: 'osrm',
            congestion: null,
          },
        ],
        [
          'a fallback route',
          {
            points: straight(3),
            distanceMiles: 40,
            source: 'osrm',
            fallback: true,
            congestion: null,
          },
        ],
        [
          'a provider that does not say where the path came from',
          { points: straight(3), distanceMiles: 40 },
        ],
      ];
      for (const [name, path] of unknown) {
        const body = (await ask(withPaths(serving(path)))).json();
        assert.ok('congestion' in body, name);
        assert.equal(body.congestion, null, name);
      }
    });

    it('sends null rather than leave out a zone that thinning leaves with no length', async () => {
      // Out along the route and straight back, then on. The server sends
      // every second point of a path this long, so the detour is not sent,
      // and neither can a zone on it be.
      const out = straight(2)[1];
      const points = [trip.origin, out, ...straight(797)];
      assert.equal(points.length, 799);
      assert.deepEqual(sampleIndices(points.length).slice(0, 3), [0, 2, 4]);
      const offsets = pathOffsets(points);
      const answer = async (zones: CongestionZone[]) =>
        (
          await ask(
            withPaths(
              serving({
                points,
                distanceMiles: 120,
                source: 'tomtom',
                congestion: congestionOn(points, zones),
              }),
            ),
          )
        ).json();

      const later = zone('later', offsets[400], offsets[500], 'moderate');
      const kept = await answer([later]);
      assert.equal(kept.points.length, MAX_ROUTE_POINTS);
      assert.deepEqual(
        kept.congestion.zones.map((z: CongestionZone) => z.id),
        ['later'],
      );

      const lost = await answer([
        zone('on the detour', 0, offsets[1], 'heavy'),
        later,
      ]);
      assert.equal(lost.points.length, MAX_ROUTE_POINTS);
      // Not a list without it, which would read as clear there.
      assert.equal(lost.congestion, null);
    });

    describe('the delay no stretch accounts for', () => {
      const minorStretch = (
        id: string,
        startMeters: number,
        endMeters: number,
        delaySeconds: number | null,
      ): MinorStretch => ({
        id,
        startMeters,
        endMeters,
        delaySeconds,
        roadName: null,
        direction: 'east',
        kind: 'jam',
      });
      // 75 minutes live against 48 with no traffic: 1620 s of delay.
      const traffic = (checkedAt = NOW.toISOString()) => ({
        level: 'moderate' as const,
        liveMinutes: 75,
        freeFlowMinutes: 48,
        checkedAt,
        source: 'tomtom' as const,
      });

      it('is worked out on the stretches sent, after thinning', async () => {
        // As above: the server does not send the detour, nor what is on it.
        const out = straight(2)[1];
        const points = [trip.origin, out, ...straight(797)];
        const offsets = pathOffsets(points);
        const body = (
          await ask(
            withPaths(
              serving({
                points,
                distanceMiles: 120,
                source: 'tomtom',
                traffic: traffic(),
                congestion: congestionOn(
                  points,
                  [zone('zone', offsets[600], offsets[700], 'moderate')],
                  [],
                  [
                    minorStretch('on the detour', 0, offsets[1], 90),
                    minorStretch('later', offsets[400], offsets[500], 60),
                  ],
                ),
              }),
            ),
          )
        ).json();
        assert.equal(body.points.length, MAX_ROUTE_POINTS);
        assert.deepEqual(
          body.congestion.minorStretches.map((m: MinorStretch) => m.id),
          ['later'],
        );
        // 1620 s less the zone's 360 and the minor stretch's 60. The 90 s on
        // the detour is not on any stretch sent, so it is left over too.
        assert.equal(body.congestion.unmarkedDelaySeconds, 1200);
        assert.equal(body.congestion.unmarkedLevel, 'moderate');
      });

      it('is graded against the traffic level sent beside it', async () => {
        const points = straight(5);
        const offsets = pathOffsets(points);
        const answer = async (checkedAt: string) =>
          (
            await ask(
              withPaths(
                serving({
                  points,
                  distanceMiles: 40,
                  source: 'tomtom',
                  traffic: traffic(checkedAt),
                  congestion: congestionOn(
                    points,
                    [
                      {
                        ...zone('zone', offsets[1], offsets[2], 'heavy'),
                        delaySeconds: 1200,
                      },
                    ],
                    [],
                    [minorStretch('minor', offsets[3], offsets[4], null)],
                  ),
                }),
              ),
            )
          ).json().congestion;
        const same = await answer(NOW.toISOString());
        assert.equal(same.unmarkedDelaySeconds, 420);
        // 420 s is over four minutes, but not a fifth of 48 minutes.
        assert.equal(same.unmarkedLevel, 'light');
        // A level read at another time says nothing about these stretches.
        const other = await answer('2026-10-21T15:05:00.000Z');
        assert.equal(other.unmarkedDelaySeconds, null);
        assert.equal(other.unmarkedLevel, null);
        assert.equal(other.zones.length, 1);
        assert.equal(other.minorStretches.length, 1);
      });
    });

    it('labels fixture congestion as the fixture', async () => {
      const points = straight(3);
      const body = (
        await ask(
          withPaths(
            serving({
              points,
              distanceMiles: 40,
              source: 'fixture',
              congestion: { ...congestionOn(points), source: 'fixture' },
            }),
          ),
        )
      ).json();
      assert.equal(body.congestion.source, 'fixture');
    });

    // The trip's line with every point half a meter or so to one side and
    // then the other: the full path is longer than the thinned one sent.
    const zigzag = (count: number): LatLng[] =>
      straight(count).map((p, i) => ({
        lat: p.lat + (i % 2 === 0 ? 0.000005 : -0.000005),
        lng: p.lng,
      }));

    it('measures zones along the thinned points it sends', async () => {
      const points = zigzag(2500);
      const full = pathOffsets(points);
      const congestion = congestionOn(
        points,
        [
          zone('a', full[1000], full[1500], 'moderate'),
          zone('b', full[2000], full[2499], 'heavy'),
        ],
        [{ startMeters: 0, endMeters: full[2499], name: 'I-80 East' }],
      );
      const body = (
        await ask(
          withPaths(
            serving({
              points,
              distanceMiles: 41.5,
              source: 'tomtom',
              congestion,
            }),
          ),
        )
      ).json();
      assert.equal(body.points.length, 400);
      const sent = pathOffsets(body.points);
      const length = sent[399];

      // The length is that of the points sent, not of the full path.
      near(body.congestion.lengthMeters, length, 1e-6);
      assert.ok(full[2499] - length > 30);

      // Point 1000 of 2499 steps is that share of the way along the line,
      // and that is where the zone starts on the points sent. Measured along
      // the full path it would have been some 20 m further on.
      const [a, b] = body.congestion.zones;
      near(a.startMeters, (length * 1000) / 2499, 1.5);
      near(a.endMeters, (length * 1500) / 2499, 1.5);
      assert.ok(full[1000] - a.startMeters > 10);
      near(b.startMeters, (length * 2000) / 2499, 1.5);
      // What ran to the end of the path ends at the end of the points sent.
      assert.equal(b.endMeters, body.congestion.lengthMeters);
      assert.equal(body.congestion.roads[0].startMeters, 0);
      assert.equal(
        body.congestion.roads[0].endMeters,
        body.congestion.lengthMeters,
      );

      // Still sorted, apart and inside the path, as the contract promises.
      for (const z of body.congestion.zones) {
        assert.ok(z.startMeters < z.endMeters);
        assert.ok(z.endMeters <= body.congestion.lengthMeters);
      }
      assert.ok(a.endMeters <= b.startMeters);
      // Nothing but the offsets changed.
      assert.deepEqual(
        { ...a, startMeters: 0, endMeters: 0 },
        { ...zone('a', 0, 0, 'moderate') },
      );
      // distanceMiles is the routing service's figure, as before.
      assert.equal(body.distanceMiles, 41.5);
    });

    it('sends only the fields of the contract, whatever else a service attached', async () => {
      const points = straight(3);
      const offsets = pathOffsets(points);
      const congestion = {
        ...congestionOn(
          points,
          [
            {
              ...zone('a', 0, offsets[1], 'moderate'),
              tec: { effectCode: 4 },
            } as CongestionZone,
          ],
          [
            {
              startMeters: 0,
              endMeters: offsets[2],
              name: 'US-50 East',
              importance: 0,
            } as RouteCongestion['roads'][number],
          ],
        ),
        apiKey: 'SECRET',
      };
      const res = await ask(
        withPaths(
          serving({ points, distanceMiles: 40, source: 'tomtom', congestion }),
        ),
      );
      const body = res.json();
      assert.deepEqual(Object.keys(body).sort(), [
        'congestion',
        'distanceMiles',
        'fallback',
        'guidance',
        'points',
        'source',
        'traffic',
      ]);
      assert.deepEqual(Object.keys(body.congestion).sort(), [
        'checkedAt',
        'lengthMeters',
        'minorStretches',
        'roads',
        'source',
        'unmarkedDelaySeconds',
        'unmarkedLevel',
        'zones',
      ]);
      assert.deepEqual(Object.keys(body.congestion.zones[0]).sort(), [
        'delaySeconds',
        'direction',
        'endMeters',
        'id',
        'kind',
        'roadName',
        'severity',
        'startMeters',
      ]);
      assert.deepEqual(Object.keys(body.congestion.roads[0]).sort(), [
        'endMeters',
        'name',
        'startMeters',
      ]);
      assert.ok(!res.body.includes('SECRET'));
    });

    describe('from TomTom', () => {
      // Eleven points in two legs, as TomTom sends a route.
      const points = straight(11);
      const tomtomRoute = (sections?: unknown) => ({
        routes: [
          {
            summary: {
              lengthInMeters: 66_800,
              travelTimeInSeconds: 3600,
              noTrafficTravelTimeInSeconds: 2880,
            },
            legs: [points.slice(0, 6), points.slice(6)].map(leg => ({
              points: leg.map(p => ({ latitude: p.lat, longitude: p.lng })),
            })),
            ...(sections === undefined ? {} : { sections }),
          },
        ],
      });
      const osrm: RoutePathProvider = {
        getPath: async () => ({
          points: straight(4),
          distanceMiles: 40,
          source: 'osrm',
          congestion: null,
        }),
      };
      /** The server as serve.ts wires it, with TomTom answering as told. */
      const tomtomServer = (answer: { status: number; body?: unknown }) => {
        const asked: URL[] = [];
        const client = new TomTomClient(
          'KEY',
          async url => {
            asked.push(new URL(url));
            return {
              ok: answer.status < 400,
              status: answer.status,
              json: async () => answer.body,
            };
          },
          { minIntervalMs: 0, maxRetries: 0 },
        );
        const paths = new FallbackPathProvider(
          new TomTomTraffic(client, { now: () => NOW.getTime() }),
          osrm,
        );
        return { app: withPaths(paths), asked };
      };
      const travelMode = {
        startPointIndex: 0,
        endPointIndex: 10,
        sectionType: 'TRAVEL_MODE',
        travelMode: 'car',
      };

      it('turns its traffic sections into zones on the route', async () => {
        const { app, asked } = tomtomServer({
          status: 200,
          body: tomtomRoute([
            travelMode,
            {
              // From the first leg into the second.
              startPointIndex: 4,
              endPointIndex: 8,
              sectionType: 'TRAFFIC',
              simpleCategory: 'JAM',
              effectiveSpeedInKmh: 18,
              delayInSeconds: 660,
              magnitudeOfDelay: 3,
              eventId: 'TTL-9',
            },
            {
              startPointIndex: 0,
              endPointIndex: 10,
              sectionType: 'IMPORTANT_ROAD_STRETCH',
              importantRoadStretchIndex: 0,
              streetName: { text: 'Lincoln Highway' },
              roadNumbers: [{ text: 'I-80 E' }],
            },
          ]),
        });
        const res = await ask(app);
        assert.equal(res.statusCode, 200);
        const body = res.json();
        const offsets = pathOffsets(body.points);
        assert.equal(body.points.length, 11);
        assert.equal(body.source, 'tomtom');
        assert.equal(body.fallback, false);
        assert.equal(body.traffic.checkedAt, NOW.toISOString());
        assert.deepEqual(body.congestion, {
          checkedAt: NOW.toISOString(),
          source: 'tomtom',
          lengthMeters: offsets[10],
          zones: [
            {
              id: 'TTL-9',
              startMeters: offsets[4],
              endMeters: offsets[8],
              severity: 'heavy',
              delaySeconds: 660,
              roadName: 'I-80 East',
              direction: 'east',
              kind: 'jam',
            },
          ],
          roads: [
            { startMeters: 0, endMeters: offsets[10], name: 'I-80 East' },
          ],
          minorStretches: [],
          // 60 minutes live against 48 with no traffic: 720 s, 660 of them
          // on the zone.
          unmarkedDelaySeconds: 60,
          unmarkedLevel: 'light',
        });
        // One request to TomTom served it all.
        assert.equal(asked.length, 1);
        assert.deepEqual(asked[0].searchParams.getAll('sectionType'), [
          'traffic',
          'importantRoadStretch',
          'travelMode',
        ]);
      });

      const traffic = (
        startPointIndex: unknown,
        endPointIndex: unknown,
        rest: object,
      ) => ({
        startPointIndex,
        endPointIndex,
        sectionType: 'TRAFFIC',
        simpleCategory: 'JAM',
        ...rest,
      });
      const congestionFor = async (...sections: object[]) => {
        const { app, asked } = tomtomServer({
          status: 200,
          body: tomtomRoute([travelMode, ...sections]),
        });
        const body = (await ask(app)).json();
        // Never more than the one request the path already cost.
        assert.equal(asked.length, 1);
        return body;
      };

      it('reports light stretches that add up to a real delay as a zone, not as clear', async () => {
        const minor = { magnitudeOfDelay: 1, delayInSeconds: 210 };
        const body = await congestionFor(
          traffic(2, 4, minor),
          traffic(4, 6, minor),
          traffic(6, 8, minor),
        );
        const offsets = pathOffsets(body.points);
        // The answer no longer says "clear" beside a slow whole-route level.
        assert.equal(body.traffic.level, 'moderate');
        assert.deepEqual(body.congestion.zones, [
          {
            id: `jam-${Math.round(offsets[2])}-${Math.round(offsets[4])}`,
            startMeters: offsets[2],
            endMeters: offsets[8],
            severity: 'heavy',
            delaySeconds: 630,
            roadName: null,
            direction: 'east',
            kind: 'jam',
          },
        ]);

        // One light stretch is still light traffic: known, and no zone.
        const light = await congestionFor(traffic(2, 4, minor));
        assert.deepEqual(light.congestion.zones, []);
      });

      it('sends minor stretches beside the zones, never with a severity', async () => {
        const body = await congestionFor(
          traffic(2, 4, { magnitudeOfDelay: 3, delayInSeconds: 600 }),
          traffic(6, 7, { magnitudeOfDelay: 1, delayInSeconds: 45 }),
          traffic(8, 9, { magnitudeOfDelay: 1 }),
        );
        const offsets = pathOffsets(body.points);
        for (const sent of body.congestion.zones) {
          assert.equal(Object.keys(sent).length, 8);
          assert.ok(['moderate', 'heavy'].includes(sent.severity));
        }
        assert.deepEqual(body.congestion.minorStretches, [
          {
            id: `jam-${Math.round(offsets[6])}-${Math.round(offsets[7])}`,
            startMeters: offsets[6],
            endMeters: offsets[7],
            delaySeconds: 45,
            roadName: null,
            direction: 'east',
            kind: 'jam',
          },
          {
            id: `jam-${Math.round(offsets[8])}-${Math.round(offsets[9])}`,
            startMeters: offsets[8],
            endMeters: offsets[9],
            delaySeconds: null,
            roadName: null,
            direction: 'east',
            kind: 'jam',
          },
        ]);
        for (const stretch of body.congestion.minorStretches) {
          assert.ok(!('severity' in stretch));
        }
        // 720 s of delay, 645 of it on the zone and the minor stretches.
        assert.equal(body.congestion.unmarkedDelaySeconds, 75);
        assert.equal(body.congestion.unmarkedLevel, 'light');
        assert.equal(body.traffic.level, 'moderate');
      });

      it('grades two moderate stretches of one jam on their summed delay', async () => {
        const moderate = { magnitudeOfDelay: 2, delayInSeconds: 360 };
        const body = await congestionFor(
          traffic(2, 4, moderate),
          traffic(4, 6, moderate),
        );
        assert.equal(body.congestion.zones.length, 1);
        assert.equal(body.congestion.zones[0].severity, 'heavy');
        assert.equal(body.congestion.zones[0].delaySeconds, 720);
      });

      it('is unknown, never clear, when TomTom grades a stretch it cannot place', async () => {
        const major = { magnitudeOfDelay: 3, delayInSeconds: 900 };
        const closure = { simpleCategory: 'ROAD_CLOSURE', magnitudeOfDelay: 4 };
        const unplaced: Array<[string, object]> = [
          ['backwards', traffic(8, 4, major)],
          ['wholly off the path', traffic(150, 180, closure)],
          ['between points', traffic(2.5, 6.5, major)],
          ['no length', traffic(5, 5, closure)],
          ['no start', traffic(undefined, 6, major)],
          ['indexes that are not numbers', traffic('2', '6', major)],
        ];
        for (const [name, section] of unplaced) {
          const body = await congestionFor(
            traffic(0, 2, { magnitudeOfDelay: 2 }),
            section,
          );
          assert.equal(body.congestion, null, name);
          // The path and the whole-route level never depended on it.
          assert.equal(body.source, 'tomtom', name);
          assert.equal(body.fallback, false, name);
          assert.equal(body.points.length, 11, name);
          assert.equal(body.traffic.level, 'moderate', name);
        }
      });

      it('names a zone that runs onto the next road after its own road and direction', async () => {
        // East along the route's first half, then due north.
        const corner = [
          ...points.slice(0, 6),
          ...Array.from({ length: 5 }, (_, i) => ({
            lat: points[5].lat + (i + 1) * 0.02,
            lng: points[5].lng,
          })),
        ];
        const client = new TomTomClient(
          'KEY',
          async () => ({
            ok: true,
            status: 200,
            json: async () => ({
              routes: [
                {
                  summary: {
                    lengthInMeters: 50_000,
                    travelTimeInSeconds: 3600,
                    noTrafficTravelTimeInSeconds: 2880,
                  },
                  legs: [
                    {
                      points: corner.map(p => ({
                        latitude: p.lat,
                        longitude: p.lng,
                      })),
                    },
                  ],
                  sections: [
                    travelMode,
                    traffic(4, 10, { magnitudeOfDelay: 2 }),
                    {
                      startPointIndex: 0,
                      endPointIndex: 5,
                      sectionType: 'IMPORTANT_ROAD_STRETCH',
                      importantRoadStretchIndex: 0,
                      roadNumbers: [{ text: 'US-50' }],
                    },
                    {
                      startPointIndex: 5,
                      endPointIndex: 10,
                      sectionType: 'IMPORTANT_ROAD_STRETCH',
                      importantRoadStretchIndex: 1,
                      roadNumbers: [{ text: 'I-5' }],
                    },
                  ],
                },
              ],
            }),
          }),
          { minIntervalMs: 0, maxRetries: 0 },
        );
        const app = withPaths(
          new TomTomTraffic(client, { now: () => NOW.getTime() }),
        );
        const body = (await ask(app)).json();
        assert.deepEqual(
          body.congestion.roads.map((road: { name: string }) => road.name),
          ['US-50 East', 'I-5 North'],
        );
        assert.equal(body.congestion.zones.length, 1);
        // Mostly on I-5 heading north, but named after US-50, which it
        // drives east: never "US-50 North".
        assert.equal(body.congestion.zones[0].roadName, 'US-50 East');
        assert.equal(body.congestion.zones[0].direction, 'east');
      });

      it('is confirmed clear when TomTom reports no traffic sections', async () => {
        const { app } = tomtomServer({
          status: 200,
          body: tomtomRoute([travelMode]),
        });
        const body = (await ask(app)).json();
        assert.deepEqual(body.congestion.zones, []);
        assert.deepEqual(body.congestion.roads, []);
        assert.equal(body.congestion.checkedAt, NOW.toISOString());
        assert.ok(body.congestion.lengthMeters > 60_000);
      });

      it('is unknown when TomTom answers without sections', async () => {
        const { app } = tomtomServer({ status: 200, body: tomtomRoute() });
        const body = (await ask(app)).json();
        assert.equal(body.source, 'tomtom');
        assert.equal(body.congestion, null);
        // The traffic level never depended on sections.
        assert.equal(body.traffic.level, 'moderate');
      });

      it('is unknown when TomTom fails and OSRM draws the route', async () => {
        const { app } = tomtomServer({ status: 503 });
        const body = (await ask(app)).json();
        assert.equal(body.source, 'osrm');
        assert.equal(body.fallback, true);
        assert.equal(body.traffic, null);
        assert.equal(body.congestion, null);
      });
    });
  });

  describe('validation', () => {
    const cases: Array<[string, unknown]> = [
      ['a missing origin', { destination: trip.destination }],
      ['a missing destination', { origin: trip.origin }],
      ['a latitude out of range', { ...trip, origin: { lat: 91, lng: 0 } }],
      [
        'a longitude out of range',
        { ...trip, destination: { lat: 0, lng: -181 } },
      ],
      ['a point missing a coordinate', { ...trip, origin: { lat: 38 } }],
      ['a point that is not an object', { ...trip, destination: 'campus' }],
      ['a body that is not an object', [trip.origin, trip.destination]],
    ];
    for (const [name, payload] of cases) {
      it(`rejects ${name}`, async () => {
        const called: Route[] = [];
        const paths: RoutePathProvider = {
          getPath: async route => {
            called.push(route);
            return { points: straight(2), distanceMiles: 41.5 };
          },
        };
        const res = await ask(withPaths(paths), payload);
        assert.equal(res.statusCode, 400);
        assert.equal(res.json().error, 'bad_request');
        assert.equal(called.length, 0);
      });
    }
  });
});

describe('sampleIndices', () => {
  it('keeps every index of a path that is short enough', () => {
    assert.deepEqual(sampleIndices(0), []);
    assert.deepEqual(sampleIndices(1), [0]);
    assert.deepEqual(sampleIndices(4, 4), [0, 1, 2, 3]);
    assert.deepEqual(sampleIndices(3, 10), [0, 1, 2]);
    assert.equal(sampleIndices(MAX_ROUTE_POINTS).length, MAX_ROUTE_POINTS);
  });

  it('keeps the first and last and strides evenly between', () => {
    assert.deepEqual(sampleIndices(10, 4), [0, 3, 6, 9]);
    assert.deepEqual(sampleIndices(101, 5), [0, 25, 50, 75, 100]);
    assert.deepEqual(sampleIndices(8, 2), [0, 7]);
    assert.deepEqual(sampleIndices(9, 1), [0, 8]);
    assert.deepEqual(sampleIndices(9, 0), [0, 8]);
  });

  it('thins to the usual limit unless told another', () => {
    const kept = sampleIndices(9999);
    assert.equal(kept.length, MAX_ROUTE_POINTS);
    assert.equal(kept[0], 0);
    assert.equal(kept[kept.length - 1], 9998);
    assert.ok(kept.every((at, i) => i === 0 || at > kept[i - 1]));
  });

  it('names exactly the points samplePath keeps', () => {
    const numbered = Array.from({ length: 1234 }, (_, i) => ({
      lat: i,
      lng: -i,
    }));
    for (const max of [2, 7, 400, 1233, 1234, 5000]) {
      assert.deepEqual(
        samplePath(numbered, max),
        sampleIndices(numbered.length, max).map(i => numbered[i]),
      );
    }
  });
});

describe('samplePath', () => {
  const numbered = (count: number): LatLng[] =>
    Array.from({ length: count }, (_, i) => ({ lat: i, lng: -i }));
  const indexes = (points: LatLng[]) => points.map(p => p.lat);

  it('returns a path that is short enough as it is', () => {
    const points = numbered(7);
    assert.equal(samplePath(points, 7), points);
    assert.equal(samplePath(points, 10), points);
    assert.deepEqual(samplePath([], 10), []);
  });

  it('keeps the first and last points and strides evenly between', () => {
    assert.deepEqual(indexes(samplePath(numbered(10), 4)), [0, 3, 6, 9]);
    assert.deepEqual(
      indexes(samplePath(numbered(101), 5)),
      [0, 25, 50, 75, 100],
    );
    assert.deepEqual(indexes(samplePath(numbered(8), 2)), [0, 7]);
  });

  it('never repeats or reorders a point, whatever the length', () => {
    for (const length of [401, 402, 799, 800, 801, 1234, 9999]) {
      const picked = indexes(samplePath(numbered(length)));
      assert.equal(picked.length, MAX_ROUTE_POINTS);
      assert.equal(picked[0], 0);
      assert.equal(picked[picked.length - 1], length - 1);
      assert.ok(picked.every((at, i) => i === 0 || at > picked[i - 1]));
    }
  });

  it('spreads the points it keeps evenly', () => {
    const picked = indexes(samplePath(numbered(1234)));
    const gaps = picked.slice(1).map((at, i) => at - picked[i]);
    // 1233 steps over 399 gaps is just over 3 each.
    assert.ok(Math.max(...gaps) - Math.min(...gaps) <= 1);
  });

  it('keeps both ends even when asked for fewer than two points', () => {
    assert.deepEqual(indexes(samplePath(numbered(9), 1)), [0, 8]);
    assert.deepEqual(indexes(samplePath(numbered(9), 0)), [0, 8]);
  });
});
