// Runs with Node's built-in test runner (`npm test` in backend/), not Jest:
// Fastify and PGlite, the in-memory Postgres the fixture uses, cannot load
// inside Jest.
import assert from 'node:assert/strict';
import { afterEach, beforeEach, describe, it } from 'node:test';
import { buildServer, MAX_ROUTE_POINTS, sampleIndices } from '../server';
import {
  pathOffsets,
  remeasureCongestion,
  RouteCongestion,
} from '../../prediction/congestion';
import {
  guidanceOn,
  remeasureGuidance,
  RouteGuidance,
} from '../../prediction/guidance';
import { FakeBaselineProvider } from '../../prediction/providers/fake';
import { NoLiveConditions } from '../../prediction/providers/live';
import {
  RoutePath,
  RoutePathProvider,
} from '../../prediction/providers/routing/types';
import { LatLng } from '../../prediction/types';
import {
  buildFixture,
  Fixture,
  MAX_FIXTURE_STEPS,
} from '../../scripts/fixture';

const NOW = new Date('2026-10-21T15:00:00Z');
const trip = {
  origin: { lat: 38.2383, lng: -122.0402 },
  destination: { lat: 38.5593, lng: -121.4237 },
};

/** A gently curving path of `count` points, so thinning changes its length. */
const curving = (count: number): LatLng[] =>
  Array.from({ length: count }, (_, i) => {
    const along = i / (count - 1);
    return {
      lat:
        trip.origin.lat +
        (trip.destination.lat - trip.origin.lat) * along +
        0.01 * Math.sin(i / 3),
      lng: trip.origin.lng + (trip.destination.lng - trip.origin.lng) * along,
    };
  });

describe('remeasureGuidance through the kept points of POST /route', () => {
  const points = curving(1000);
  const kept = sampleIndices(points.length);
  const thinned = pathOffsets(kept.map(i => points[i]));
  const full = pathOffsets(points);

  it('thins the path at all', () => {
    assert.equal(kept.length, MAX_ROUTE_POINTS);
    assert.ok(thinned[thinned.length - 1] < full[full.length - 1]);
  });

  it('lands a step at a kept point exactly on it', () => {
    const at = kept[137];
    const guidance = guidanceOn(points, 'tomtom', [
      { atMeters: 0, maneuver: 'depart', road: null },
      { atMeters: full[at], maneuver: 'turn_left', road: 'J Street' },
      { atMeters: full[full.length - 1], maneuver: 'arrive', road: null },
    ])!;
    const moved = remeasureGuidance(guidance, points, kept)!;
    assert.equal(moved.lengthMeters, thinned[thinned.length - 1]);
    assert.deepEqual(moved.steps, [
      { atMeters: 0, maneuver: 'depart', road: null },
      { atMeters: thinned[137], maneuver: 'turn_left', road: 'J Street' },
      {
        atMeters: thinned[thinned.length - 1],
        maneuver: 'arrive',
        road: null,
      },
    ]);
  });

  it('is on the same measure as the congestion', () => {
    // Between two kept points, so it is carried, not merely looked up.
    const step = (full[kept[200]] + full[kept[201]]) / 2 + 3;
    const end = full[kept[300]];
    const congestion: RouteCongestion = {
      checkedAt: NOW.toISOString(),
      source: 'tomtom',
      lengthMeters: full[full.length - 1],
      zones: [],
      roads: [{ startMeters: step, endMeters: end, name: 'US-50 East' }],
      minorStretches: [],
    };
    const guidance = guidanceOn(points, 'tomtom', [
      { atMeters: step, maneuver: 'ramp_right', road: 'US-50' },
    ])!;
    const zones = remeasureCongestion(congestion, points, kept)!;
    const turns = remeasureGuidance(guidance, points, kept)!;
    assert.equal(turns.lengthMeters, zones.lengthMeters);
    assert.equal(turns.steps[0].atMeters, zones.roads[0].startMeters);
  });
});

describe('POST /route guidance', () => {
  const serving = (path: RoutePath): RoutePathProvider => ({
    getPath: async () => path,
  });
  const ask = (path: RoutePath) =>
    buildServer({
      providers: {
        baseline: new FakeBaselineProvider(() => 35),
        live: new NoLiveConditions(),
      },
      paths: serving(path),
      now: () => NOW,
    }).inject({ method: 'POST', url: '/route', payload: trip });

  it('is null when the router gave none', async () => {
    const res = await ask({ points: curving(5), distanceMiles: 40 });
    assert.equal(res.statusCode, 200);
    assert.ok('guidance' in res.json());
    assert.equal(res.json().guidance, null);
  });

  it('sends it measured along the thinned points, with only the wire fields', async () => {
    const points = curving(1000);
    const full = pathOffsets(points);
    const kept = sampleIndices(points.length);
    const thinned = pathOffsets(kept.map(i => points[i]));
    const guidance = {
      ...guidanceOn(points, 'osrm', [
        { atMeters: 0, maneuver: 'depart', road: 'J Street' },
        { atMeters: full[kept[50]], maneuver: 'merge', road: 'US-50' },
        { atMeters: full[999], maneuver: 'arrive', road: null },
      ])!,
      apiKey: 'SECRET',
    } as RouteGuidance;
    const res = await ask({
      points,
      distanceMiles: 40,
      source: 'osrm',
      fallback: true,
      congestion: null,
      guidance,
    });
    assert.equal(res.statusCode, 200);
    const body = res.json();
    assert.equal(body.congestion, null);
    assert.equal(body.points.length, MAX_ROUTE_POINTS);
    assert.deepEqual(body.guidance, {
      source: 'osrm',
      lengthMeters: thinned[thinned.length - 1],
      steps: [
        { atMeters: 0, maneuver: 'depart', road: 'J Street' },
        { atMeters: thinned[50], maneuver: 'merge', road: 'US-50' },
        {
          atMeters: thinned[thinned.length - 1],
          maneuver: 'arrive',
          road: null,
        },
      ],
    });
    assert.ok(!res.body.includes('SECRET'));
  });

  it('never reads a vehicle position sent with the request', async () => {
    const res = await buildServer({
      providers: {
        baseline: new FakeBaselineProvider(() => 35),
        live: new NoLiveConditions(),
      },
      paths: serving({ points: curving(5), distanceMiles: 40 }),
      now: () => NOW,
    }).inject({
      method: 'POST',
      url: '/route',
      payload: { ...trip, vehicle: { lat: 38.3, lng: -121.9 } },
    });
    // Unknown members are stripped, never read: the answer is the same.
    assert.equal(res.statusCode, 200);
    assert.equal(res.json().guidance, null);
  });
});

describe('fixture guidance', () => {
  const START = new Date('2026-11-20T13:00:00.000Z');
  let fixture: Fixture;

  beforeEach(async () => {
    fixture = await buildFixture({ now: START, log: () => undefined });
  });

  afterEach(async () => {
    await fixture.close();
  });

  const post = (url: string, payload?: object) =>
    fixture.app.inject({ method: 'POST', url, payload });
  const route = async () => (await post('/route', trip)).json();

  it('departs and arrives by default, labelled fixture, live or not', async () => {
    const body = await route();
    const length = pathOffsets(body.points)[body.points.length - 1];
    const expected = {
      source: 'fixture',
      lengthMeters: length,
      steps: [
        { atMeters: 0, maneuver: 'depart', road: null },
        { atMeters: length, maneuver: 'arrive', road: null },
      ],
    };
    assert.equal(body.congestion, null);
    assert.deepEqual(body.guidance, expected);
    await post('/fixture/live', { available: true });
    const live = await route();
    assert.deepEqual(live.guidance, expected);
    assert.equal(live.guidance.lengthMeters, live.congestion.lengthMeters);
  });

  it('serves the steps it is given with every route, sorted, until cleared', async () => {
    const steps = [
      { atFraction: 1, maneuver: 'arrive', road: null },
      { atFraction: 0, maneuver: 'depart', road: '  J Street ' },
      { atFraction: 0.25, maneuver: 'ramp_right', road: 'US-50' },
      { atFraction: 0.5, maneuver: 'keep_left', road: '   ' },
    ];
    const set = await post('/fixture/guidance', { steps });
    assert.equal(set.statusCode, 200);
    assert.deepEqual(set.json(), {
      guidance: {
        steps: [
          { atFraction: 0, maneuver: 'depart', road: 'J Street' },
          { atFraction: 0.25, maneuver: 'ramp_right', road: 'US-50' },
          { atFraction: 0.5, maneuver: 'keep_left', road: null },
          { atFraction: 1, maneuver: 'arrive', road: null },
        ],
      },
    });
    const body = await route();
    const length = body.guidance.lengthMeters;
    assert.deepEqual(
      body.guidance.steps.map((s: { maneuver: string }) => s.maneuver),
      ['depart', 'ramp_right', 'keep_left', 'arrive'],
    );
    assert.ok(Math.abs(body.guidance.steps[1].atMeters - length / 4) < 1e-6);
    assert.ok(Math.abs(body.guidance.steps[2].atMeters - length / 2) < 1e-6);

    const cleared = await post('/fixture/guidance', { steps: [] });
    assert.deepEqual(cleared.json(), { guidance: { steps: [] } });
    assert.deepEqual(
      (await route()).guidance.steps.map(
        (s: { maneuver: string }) => s.maneuver,
      ),
      ['depart', 'arrive'],
    );
  });

  it('refuses steps it cannot serve, and keeps the ones it had', async () => {
    await post('/fixture/guidance', {
      steps: [{ atFraction: 0.5, maneuver: 'u_turn', road: null }],
    });
    const bad = [
      {},
      { steps: [{ atFraction: 1.5, maneuver: 'depart', road: null }] },
      { steps: [{ atFraction: 0.5, maneuver: 'teleport', road: null }] },
      { steps: [{ atFraction: 0.5, maneuver: 'depart' }] },
      {
        steps: [{ atFraction: 0.5, maneuver: 'depart', road: 'x'.repeat(81) }],
      },
      {
        steps: Array.from({ length: MAX_FIXTURE_STEPS + 1 }, () => ({
          atFraction: 0.5,
          maneuver: 'straight',
          road: null,
        })),
      },
    ];
    for (const payload of bad) {
      const res = await post('/fixture/guidance', payload);
      assert.equal(res.statusCode, 400, JSON.stringify(payload).slice(0, 80));
    }
    assert.deepEqual(
      (await route()).guidance.steps.map(
        (s: { maneuver: string }) => s.maneuver,
      ),
      ['u_turn'],
    );
  });

  it('prints one fixture /route answer when asked', async () => {
    await post('/fixture/live', { available: true });
    await post('/fixture/congestion', {
      zones: [
        {
          startFraction: 0.3,
          endFraction: 0.4,
          severity: 'moderate',
          delayMinutes: 6,
          roadName: 'US-50 East',
        },
      ],
    });
    await post('/fixture/guidance', {
      steps: [
        { atFraction: 0, maneuver: 'depart', road: 'J Street' },
        { atFraction: 0.25, maneuver: 'ramp_right', road: 'US-50' },
        { atFraction: 1, maneuver: 'arrive', road: null },
      ],
    });
    const res = await post('/route', trip);
    assert.equal(res.statusCode, 200);
    const body = res.json();
    const length = pathOffsets(body.points)[body.points.length - 1];
    assert.equal(body.guidance.lengthMeters, length);
    assert.equal(body.guidance.lengthMeters, body.congestion.lengthMeters);
    assert.deepEqual(
      body.guidance.steps.map(
        (s: { maneuver: string; road: string | null }) => [s.maneuver, s.road],
      ),
      [
        ['depart', 'J Street'],
        ['ramp_right', 'US-50'],
        ['arrive', null],
      ],
    );
    assert.ok(Math.abs(body.guidance.steps[1].atMeters - length / 4) < 1e-6);
    if (process.env.PRINT_FIXTURE_ROUTE) {
      console.log(JSON.stringify(res.json(), null, 2));
    }
  });
});
