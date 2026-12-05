import { FetchLike } from '../../util/http';
import { TomTomPathProvider, TomTomClient } from '../providers/routing/tomtom';
import { RoutingError } from '../providers/routing/types';
import { Route } from '../types';

const KEY = 'SECRETKEY123';
const route: Route = {
  origin: { lat: 38.2383, lng: -122.0402 },
  destination: { lat: 38.5593, lng: -121.4237 },
};

const body = {
  routes: [
    {
      summary: {
        lengthInMeters: 80467.2, // 50 miles
        travelTimeInSeconds: 3540,
        noTrafficTravelTimeInSeconds: 3180,
      },
      legs: [
        {
          points: [
            { latitude: 38.2383, longitude: -122.0402 },
            { latitude: 38.4, longitude: -121.7 },
          ],
        },
        { points: [{ latitude: 38.5593, longitude: -121.4237 }] },
      ],
    },
  ],
};

/** A fake clock: sleeping advances it, so spacing can be checked exactly. */
function fakeEnv(responses: Array<{ status: number; body?: unknown }>) {
  let clock = 0;
  const sent: Array<{ at: number; url: string }> = [];
  const sleeps: number[] = [];
  let next = 0;
  const fetchFn: FetchLike = async url => {
    sent.push({ at: clock, url });
    const r = responses[Math.min(next++, responses.length - 1)];
    return {
      ok: r.status < 400,
      status: r.status,
      json: async () => r.body ?? body,
    };
  };
  const options = {
    now: () => clock,
    sleep: async (ms: number) => {
      sleeps.push(ms);
      clock += ms;
    },
  };
  return { fetchFn, options, sent, sleeps };
}

describe('TomTomClient', () => {
  it('reads the path, distance and both travel times', async () => {
    const { fetchFn, options } = fakeEnv([{ status: 200 }]);
    const result = await new TomTomClient(KEY, fetchFn, options).route(route);
    expect(result.points).toEqual([
      { lat: 38.2383, lng: -122.0402 },
      { lat: 38.4, lng: -121.7 },
      { lat: 38.5593, lng: -121.4237 },
    ]);
    expect(result.distanceMiles).toBeCloseTo(50);
    expect(result.noTrafficMinutes).toBe(53);
    expect(result.noTrafficReported).toBe(true);
    expect(result.travelMinutes).toBe(59);
  });

  it('says when TomTom left out the no-traffic time', async () => {
    const [only] = body.routes;
    const summary = {
      lengthInMeters: only.summary.lengthInMeters,
      travelTimeInSeconds: only.summary.travelTimeInSeconds,
    };
    const { fetchFn, options } = fakeEnv([
      { status: 200, body: { routes: [{ ...only, summary }] } },
    ]);
    const result = await new TomTomClient(KEY, fetchFn, options).route(route);
    // Unchanged for existing callers: the travel time stands in.
    expect(result.noTrafficMinutes).toBe(59);
    expect(result.noTrafficReported).toBe(false);
  });

  it("reads TomTom's own traffic delay only when it gives a number", async () => {
    const [only] = body.routes;
    const withDelay = (trafficDelayInSeconds: unknown) =>
      fakeEnv([
        {
          status: 200,
          body: {
            routes: [
              { ...only, summary: { ...only.summary, trafficDelayInSeconds } },
            ],
          },
        },
      ]);
    const read = async (trafficDelayInSeconds: unknown) => {
      const { fetchFn, options } = withDelay(trafficDelayInSeconds);
      return new TomTomClient(KEY, fetchFn, options).route(route);
    };
    expect((await read(312)).trafficDelaySeconds).toBe(312);
    expect((await read(0)).trafficDelaySeconds).toBe(0);
    for (const missing of [undefined, null, '312', Infinity]) {
      expect('trafficDelaySeconds' in (await read(missing))).toBe(false);
    }
  });

  it('asks for traffic and puts a departure time on the local clock', async () => {
    const { fetchFn, options, sent } = fakeEnv([{ status: 200 }]);
    await new TomTomClient(KEY, fetchFn, options).route(
      route,
      new Date('2026-10-21T14:00:00Z'), // 07:00 Pacific daylight time
    );
    const url = new URL(sent[0].url);
    expect(url.pathname).toBe(
      '/routing/1/calculateRoute/38.2383,-122.0402:38.5593,-121.4237/json',
    );
    expect(url.searchParams.get('traffic')).toBe('true');
    expect(url.searchParams.get('computeTravelTimeFor')).toBe('all');
    expect(url.searchParams.get('departAt')).toBe('2026-10-21T07:00:00-07:00');
    expect(url.searchParams.get('key')).toBe(KEY);
  });

  it('leaves out the departure time when none is given', async () => {
    const { fetchFn, options, sent } = fakeEnv([{ status: 200 }]);
    await new TomTomClient(KEY, fetchFn, options).route(route);
    expect(new URL(sent[0].url).searchParams.has('departAt')).toBe(false);
  });

  it('spaces requests out', async () => {
    const { fetchFn, options, sent } = fakeEnv([{ status: 200 }]);
    const client = new TomTomClient(KEY, fetchFn, {
      ...options,
      minIntervalMs: 300,
    });
    await Promise.all([
      client.route(route),
      client.route(route),
      client.route(route),
    ]);
    expect(sent.map(s => s.at)).toEqual([0, 300, 600]);
  });

  it('retries after a rate limit, waiting longer each time', async () => {
    const { fetchFn, options, sent, sleeps } = fakeEnv([
      { status: 429 },
      { status: 429 },
      { status: 200 },
    ]);
    const result = await new TomTomClient(KEY, fetchFn, {
      ...options,
      minIntervalMs: 0,
    }).route(route);
    expect(result.travelMinutes).toBe(59);
    expect(sent).toHaveLength(3);
    expect(sleeps).toEqual([1000, 2000]);
  });

  it('gives up after its retries with an error that hides the key', async () => {
    const { fetchFn, options, sent } = fakeEnv([{ status: 429 }]);
    const client = new TomTomClient(KEY, fetchFn, {
      ...options,
      minIntervalMs: 0,
      maxRetries: 1,
    });
    const error = await client.route(route).catch((e: Error) => e);
    expect(error).toBeInstanceOf(RoutingError);
    expect((error as Error).message).toBe('TomTom request failed: HTTP 429');
    expect((error as Error).message).not.toContain(KEY);
    expect(sent).toHaveLength(2);
  });

  it('does not retry other errors', async () => {
    const { fetchFn, options, sent } = fakeEnv([{ status: 403 }]);
    await expect(
      new TomTomClient(KEY, fetchFn, options).route(route),
    ).rejects.toThrow('HTTP 403');
    expect(sent).toHaveLength(1);
  });

  it('fails clearly when TomTom finds no route', async () => {
    const { fetchFn, options } = fakeEnv([
      { status: 200, body: { routes: [] } },
    ]);
    await expect(
      new TomTomClient(KEY, fetchFn, options).route(route),
    ).rejects.toThrow('TomTom found no route');
  });

  it('keeps working after one request fails', async () => {
    const { fetchFn, options } = fakeEnv([{ status: 500 }, { status: 200 }]);
    const client = new TomTomClient(KEY, fetchFn, {
      ...options,
      minIntervalMs: 0,
    });
    const [first, second] = await Promise.allSettled([
      client.route(route),
      client.route(route),
    ]);
    expect(first.status).toBe('rejected');
    expect(second.status).toBe('fulfilled');
  });
});

describe('TomTomClient sections', () => {
  const [only] = body.routes;
  /** The route TomTom answers with, with the given `sections` member. */
  const withSections = (sections: unknown) => ({
    routes: [{ ...only, sections }],
  });
  const travelMode = {
    startPointIndex: 0,
    endPointIndex: 2,
    sectionType: 'TRAVEL_MODE',
    travelMode: 'car',
  };
  const read = async (answer: unknown, departAt?: Date) => {
    const { fetchFn, options } = fakeEnv([{ status: 200, body: answer }]);
    return new TomTomClient(KEY, fetchFn, options).route(route, departAt);
  };

  it('asks a "now" route where the traffic is and which roads it follows', async () => {
    const { fetchFn, options, sent } = fakeEnv([{ status: 200 }]);
    await new TomTomClient(KEY, fetchFn, options).route(route);
    const url = new URL(sent[0].url);
    expect(url.searchParams.getAll('sectionType')).toEqual([
      'traffic',
      'importantRoadStretch',
      'travelMode',
    ]);
    // Everything it asked before, it still asks.
    expect(url.searchParams.get('traffic')).toBe('true');
    expect(url.searchParams.get('travelMode')).toBe('car');
    expect(url.searchParams.get('routeType')).toBe('fastest');
    expect(url.searchParams.get('computeTravelTimeFor')).toBe('all');
    expect(url.searchParams.has('departAt')).toBe(false);
  });

  it('does not ask a prediction for sections', async () => {
    const { fetchFn, options, sent } = fakeEnv([{ status: 200 }]);
    await new TomTomClient(KEY, fetchFn, options).route(
      route,
      new Date('2026-10-21T14:00:00Z'),
    );
    const url = new URL(sent[0].url);
    expect(url.searchParams.has('departAt')).toBe(true);
    expect(url.searchParams.getAll('sectionType')).toEqual([]);
  });

  it('reads the stretches with traffic and the roads', async () => {
    const result = await read(
      withSections([
        travelMode,
        {
          startPointIndex: 0,
          endPointIndex: 1,
          sectionType: 'TRAFFIC',
          simpleCategory: 'JAM',
          effectiveSpeedInKmh: 24,
          delayInSeconds: 360,
          magnitudeOfDelay: 2,
          tec: { causes: [{ mainCauseCode: 1 }], effectCode: 4 },
          eventId: 'TTL-42',
        },
        {
          startPointIndex: 1,
          endPointIndex: 2,
          sectionType: 'TRAFFIC',
          simpleCategory: 'ROAD_CLOSURE',
          magnitudeOfDelay: 4,
        },
        {
          startPointIndex: 0,
          endPointIndex: 1,
          sectionType: 'IMPORTANT_ROAD_STRETCH',
          importantRoadStretchIndex: 0,
          streetName: { text: 'Capital City Freeway' },
          roadNumbers: [{ text: 'I-80 Bus' }, { text: 'US-50' }],
        },
        {
          startPointIndex: 1,
          endPointIndex: 2,
          sectionType: 'IMPORTANT_ROAD_STRETCH',
          importantRoadStretchIndex: 1,
          streetName: { text: 'J Street' },
        },
      ]),
    );
    expect(result.sections).toEqual({
      traffic: [
        {
          startPointIndex: 0,
          endPointIndex: 1,
          simpleCategory: 'JAM',
          magnitudeOfDelay: 2,
          delaySeconds: 360,
          eventId: 'TTL-42',
        },
        {
          startPointIndex: 1,
          endPointIndex: 2,
          simpleCategory: 'ROAD_CLOSURE',
          magnitudeOfDelay: 4,
          delaySeconds: undefined,
          eventId: undefined,
        },
      ],
      roads: [
        {
          startPointIndex: 0,
          endPointIndex: 1,
          importance: 0,
          roadNumbers: ['I-80 Bus', 'US-50'],
          streetName: 'Capital City Freeway',
        },
        {
          startPointIndex: 1,
          endPointIndex: 2,
          importance: 1,
          roadNumbers: [],
          streetName: 'J Street',
        },
      ],
    });
    // The rest of the route reads as it always has.
    expect(result.points).toHaveLength(3);
    expect(result.travelMinutes).toBe(59);
  });

  it('knows nothing about congestion when the answer has no sections', async () => {
    // The fixture body is TomTom's answer as it was before sections.
    expect((await read(body)).sections).toBeUndefined();
    expect((await read(withSections(null))).sections).toBeUndefined();
    expect((await read(withSections('none'))).sections).toBeUndefined();
    expect(
      (await read(withSections({ 0: travelMode }))).sections,
    ).toBeUndefined();
  });

  it('knows nothing when the list is empty: an honoured request always has a travel-mode section', async () => {
    expect((await read(withSections([]))).sections).toBeUndefined();
  });

  it('reads sections with no traffic among them as a route with no traffic', async () => {
    expect((await read(withSections([travelMode]))).sections).toEqual({
      traffic: [],
      roads: [],
    });
  });

  it('does not read the sections of a prediction, which say nothing of traffic', async () => {
    const result = await read(
      withSections([travelMode]),
      new Date('2026-10-21T14:00:00Z'),
    );
    expect(result.sections).toBeUndefined();
  });

  it('passes point indexes on as they came, for the path to be checked against', async () => {
    const traffic = (startPointIndex: unknown, endPointIndex: unknown) => ({
      startPointIndex,
      endPointIndex,
      sectionType: 'TRAFFIC',
      simpleCategory: 'JAM',
      magnitudeOfDelay: 3,
    });
    const result = await read(
      withSections([
        travelMode,
        traffic(-4, 900), // off both ends
        traffic(2, 1), // backwards
        traffic(0.5, 1.5), // not whole
      ]),
    );
    expect(
      result.sections?.traffic.map(s => [s.startPointIndex, s.endPointIndex]),
    ).toEqual([
      [-4, 900],
      [2, 1],
      [0.5, 1.5],
    ]);
  });

  it('skips a section it cannot read and keeps the rest', async () => {
    const good = {
      startPointIndex: 0,
      endPointIndex: 2,
      sectionType: 'TRAFFIC',
      simpleCategory: 'JAM',
      magnitudeOfDelay: 3,
    };
    const result = await read(
      withSections([
        null,
        'TRAFFIC',
        42,
        { startPointIndex: 0, endPointIndex: 2 },
        { ...good, sectionType: 'TUNNEL' },
        { ...good, sectionType: 'TUNNEL', startPointIndex: undefined },
        { ...good, sectionType: undefined },
        // A road without both indexes names nothing; no traffic is lost.
        {
          sectionType: 'IMPORTANT_ROAD_STRETCH',
          startPointIndex: 0,
          streetName: { text: 'J Street' },
        },
        good,
      ]),
    );
    expect(result.sections?.traffic).toHaveLength(1);
    expect(result.sections?.traffic[0].startPointIndex).toBe(0);
    expect(result.sections?.roads).toEqual([]);
  });

  // Traffic that cannot be placed is traffic somewhere unknown. Skipping it
  // would leave a list that reads as "no traffic there", so nothing is known.
  it('knows nothing when a traffic section does not say where it is', async () => {
    const good = {
      startPointIndex: 0,
      endPointIndex: 2,
      sectionType: 'TRAFFIC',
      simpleCategory: 'JAM',
      magnitudeOfDelay: 3,
    };
    const unplaced: object[] = [
      { sectionType: 'TRAFFIC' },
      { sectionType: 'traffic', simpleCategory: 'JAM', magnitudeOfDelay: 3 },
      { ...good, startPointIndex: '0' },
      { ...good, endPointIndex: null },
      { ...good, startPointIndex: NaN },
      { ...good, endPointIndex: undefined },
    ];
    for (const section of unplaced) {
      const result = await read(withSections([travelMode, good, section]));
      expect(result.sections).toBeUndefined();
      // The rest of the route reads as it always has.
      expect(result.points).toHaveLength(3);
      expect(result.travelMinutes).toBe(59);
    }
  });

  it('reads a field of the wrong type as missing', async () => {
    const result = await read(
      withSections([
        {
          startPointIndex: 0,
          endPointIndex: 2,
          sectionType: 'traffic',
          simpleCategory: 7,
          magnitudeOfDelay: 'major',
          delayInSeconds: '360',
          eventId: 99,
        },
        {
          startPointIndex: 0,
          endPointIndex: 2,
          sectionType: 'importantRoadStretch',
          importantRoadStretchIndex: 'first',
          streetName: 'Plain Street',
          roadNumbers: [{ text: 'US-50' }, 'CA-99', { text: 5 }, null, ''],
        },
        {
          startPointIndex: 0,
          endPointIndex: 1,
          sectionType: 'IMPORTANT_ROAD_STRETCH',
          roadNumbers: 'I-80',
        },
      ]),
    );
    expect(result.sections).toEqual({
      traffic: [
        {
          startPointIndex: 0,
          endPointIndex: 2,
          simpleCategory: undefined,
          magnitudeOfDelay: undefined,
          delaySeconds: undefined,
          eventId: undefined,
        },
      ],
      roads: [
        {
          startPointIndex: 0,
          endPointIndex: 2,
          importance: Infinity,
          roadNumbers: ['US-50', 'CA-99'],
          streetName: 'Plain Street',
        },
        {
          startPointIndex: 0,
          endPointIndex: 1,
          importance: Infinity,
          roadNumbers: [],
          streetName: undefined,
        },
      ],
    });
  });
});

describe('TomTomClient incidents', () => {
  const incident = (road: string[] | undefined) => ({
    geometry: { coordinates: [[-121.9, 38.4]] },
    properties: {
      id: 'x',
      magnitudeOfDelay: 3,
      delay: 600,
      roadNumbers: road,
      events: [{ description: 'Accident' }],
    },
  });
  const read = async (road: string[] | undefined) => {
    const { fetchFn, options, sent } = fakeEnv([
      { status: 200, body: { incidents: [incident(road)] } },
    ]);
    const [parsed] = await new TomTomClient(KEY, fetchFn, options).incidents({
      minLat: 38,
      minLng: -122,
      maxLat: 39,
      maxLng: -121,
    });
    return { parsed, url: new URL(sent[0].url) };
  };

  it('asks for a box in longitude, latitude order', async () => {
    const { url } = await read(['I-80 W']);
    expect(url.pathname).toBe('/traffic/services/5/incidentDetails');
    expect(url.searchParams.get('bbox')).toBe('-122,38,-121,39');
    expect(url.searchParams.get('timeValidityFilter')).toBe('present');
  });

  it('reads the incident, with coordinates as latitude and longitude', async () => {
    const { parsed } = await read(['I-80 W']);
    expect(parsed).toMatchObject({
      id: 'x',
      description: 'Accident',
      road: 'I-80 W',
      magnitude: 3,
      delayMinutes: 10,
      points: [{ lat: 38.4, lng: -121.9 }],
    });
  });

  it.each([
    [['I-80 W'], 'W'],
    [['CA-113 S'], 'S'],
    [['I-80 Bus E'], 'E'],
    [['I-80'], undefined],
    [['I-80 Bus'], undefined],
    [['SR-12 West'], undefined],
    [[], undefined],
    [undefined, undefined],
  ])('reads the direction from %p as %p', async (road, compass) => {
    expect((await read(road)).parsed.compass).toBe(compass);
  });
});

describe('TomTomPathProvider', () => {
  it("returns the path with TomTom's no-traffic time as free-flow", async () => {
    const { fetchFn, options } = fakeEnv([{ status: 200 }]);
    const path = await new TomTomPathProvider(
      new TomTomClient(KEY, fetchFn, options),
    ).getPath(route);
    expect(path.points).toHaveLength(3);
    expect(path.distanceMiles).toBeCloseTo(50);
    expect(path.freeFlowMinutes).toBe(53);
  });
});
