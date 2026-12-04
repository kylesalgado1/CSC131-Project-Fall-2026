import { FetchLike } from '../../util/http';
import { pathOffsets } from '../congestion';
import {
  GUIDANCE_MANEUVERS,
  guidanceOn,
  osrmManeuver,
  remeasureGuidance,
  RouteGuidance,
  SKIP_STEP,
  tomTomManeuver,
} from '../guidance';
import { FallbackPathProvider } from '../providers/fallback';
import { OsrmPathProvider, osrmGuidance } from '../providers/routing/osrm';
import { TomTomClient, TomTomPathProvider } from '../providers/routing/tomtom';
import { RoutePath, RoutePathProvider } from '../providers/routing/types';
import { LatLng, Route } from '../types';

const route: Route = {
  origin: { lat: 38.5, lng: -121.5 },
  destination: { lat: 38.5, lng: -121.4 },
};

/** An eastbound road along latitude 38.5, `count` points 0.01 degrees apart. */
const road = (count: number): LatLng[] =>
  Array.from({ length: count }, (_, i) => ({
    lat: 38.5,
    lng: -121.5 + i * 0.01,
  }));

describe('tomTomManeuver', () => {
  it.each([
    ['DEPART', 'depart'],
    ['ARRIVE', 'arrive'],
    ['ARRIVE_LEFT', 'arrive'],
    ['ARRIVE_RIGHT', 'arrive'],
    ['STRAIGHT', 'straight'],
    ['FOLLOW', 'straight'],
    ['SWITCH_PARALLEL_ROAD', 'straight'],
    ['SWITCH_MAIN_ROAD', 'straight'],
    ['KEEP_LEFT', 'keep_left'],
    ['KEEP_RIGHT', 'keep_right'],
    ['BEAR_LEFT', 'slight_left'],
    ['BEAR_RIGHT', 'slight_right'],
    ['TURN_LEFT', 'turn_left'],
    ['TURN_RIGHT', 'turn_right'],
    ['SHARP_LEFT', 'sharp_left'],
    ['SHARP_RIGHT', 'sharp_right'],
    ['MAKE_UTURN', 'u_turn'],
    ['TRY_MAKE_UTURN', 'u_turn'],
    ['ROUNDABOUT_CROSS', 'roundabout'],
    ['ROUNDABOUT_LEFT', 'roundabout'],
    ['ROUNDABOUT_RIGHT', 'roundabout'],
    ['ROUNDABOUT_BACK', 'roundabout'],
    ['ENTER_MOTORWAY', 'merge'],
    ['ENTER_FREEWAY', 'merge'],
    ['ENTER_HIGHWAY', 'merge'],
    ['ENTRANCE_RAMP', 'ramp_right'],
    ['TAKE_EXIT', 'ramp_right'],
    ['MOTORWAY_EXIT_LEFT', 'ramp_left'],
    ['MOTORWAY_EXIT_RIGHT', 'ramp_right'],
    ['WAYPOINT_LEFT', SKIP_STEP],
    ['WAYPOINT_REACHED', SKIP_STEP],
  ])('maps %s to %s', (code, expected) => {
    expect(tomTomManeuver(code)).toBe(expected);
  });

  it('puts a ramp or exit on the side TomTom turns to', () => {
    expect(tomTomManeuver('TAKE_EXIT', -30)).toBe('ramp_left');
    expect(tomTomManeuver('ENTRANCE_RAMP', -5)).toBe('ramp_left');
    expect(tomTomManeuver('TAKE_EXIT', 30)).toBe('ramp_right');
    expect(tomTomManeuver('TAKE_EXIT', 0)).toBe('ramp_right');
  });

  it('without a turn angle, puts a ramp on the side traffic keeps to', () => {
    expect(tomTomManeuver('TAKE_EXIT', undefined, 'LEFT')).toBe('ramp_left');
    expect(tomTomManeuver('ENTRANCE_RAMP', 0, 'LEFT')).toBe('ramp_left');
    expect(tomTomManeuver('TAKE_EXIT', undefined, 'RIGHT')).toBe('ramp_right');
    // An angle to one side wins over the side of the road.
    expect(tomTomManeuver('TAKE_EXIT', 25, 'LEFT')).toBe('ramp_right');
  });

  it('knows nothing of a code it was not told about', () => {
    expect(tomTomManeuver('TAKE_FERRY')).toBeUndefined();
    expect(tomTomManeuver('')).toBeUndefined();
  });

  it('only ever answers wire maneuvers', () => {
    for (const code of ['DEPART', 'TAKE_EXIT', 'ROUNDABOUT_BACK']) {
      expect(GUIDANCE_MANEUVERS).toContain(tomTomManeuver(code));
    }
  });
});

describe('osrmManeuver', () => {
  it.each([
    ['depart', undefined, 'depart'],
    ['arrive', 'left', 'arrive'],
    ['turn', 'left', 'turn_left'],
    ['turn', 'right', 'turn_right'],
    ['turn', 'slight left', 'slight_left'],
    ['turn', 'slight right', 'slight_right'],
    ['turn', 'sharp left', 'sharp_left'],
    ['turn', 'sharp right', 'sharp_right'],
    ['turn', 'uturn', 'u_turn'],
    ['turn', 'straight', 'straight'],
    ['end of road', 'left', 'turn_left'],
    ['end of road', 'right', 'turn_right'],
    ['new name', 'straight', 'straight'],
    ['continue', 'slight left', 'slight_left'],
    ['continue', 'left', 'turn_left'],
    ['continue', 'straight', 'straight'],
    ['continue', undefined, 'straight'],
    ['continue', 'uturn', 'u_turn'],
    ['notification', undefined, 'straight'],
    ['merge', 'slight left', 'merge'],
    ['on ramp', 'slight left', 'ramp_left'],
    ['on ramp', 'right', 'ramp_right'],
    ['off ramp', 'sharp left', 'ramp_left'],
    ['off ramp', 'slight right', 'ramp_right'],
    ['ramp', 'left', 'ramp_left'],
    ['ramp', 'sharp right', 'ramp_right'],
    ['on ramp', 'straight', 'straight'],
    ['off ramp', 'straight', 'straight'],
    ['fork', 'slight left', 'keep_left'],
    ['fork', 'slight right', 'keep_right'],
    ['fork', 'left', 'keep_left'],
    ['fork', 'sharp right', 'keep_right'],
    ['fork', 'straight', 'straight'],
    ['roundabout', 'right', 'roundabout'],
    ['rotary', undefined, 'roundabout'],
    ['roundabout turn', 'left', 'roundabout'],
    ['exit roundabout', 'right', 'roundabout'],
    ['exit rotary', 'right', 'roundabout'],
  ])('maps %s / %s to %s', (type, modifier, expected) => {
    expect(osrmManeuver(type, modifier)).toBe(expected);
  });

  it('cannot tell a turn without a direction, or an unknown type', () => {
    expect(osrmManeuver('turn')).toBeUndefined();
    expect(osrmManeuver('turn', 'sideways')).toBeUndefined();
    expect(osrmManeuver('teleport', 'left')).toBeUndefined();
  });

  it('gives a ramp or fork no side its modifier does not name', () => {
    expect(osrmManeuver('off ramp')).toBeUndefined();
    expect(osrmManeuver('on ramp', '')).toBeUndefined();
    expect(osrmManeuver('ramp', 'uturn')).toBeUndefined();
    expect(osrmManeuver('off ramp', 'sideways')).toBeUndefined();
    expect(osrmManeuver('fork')).toBeUndefined();
    expect(osrmManeuver('fork', 'uturn')).toBeUndefined();
    expect(osrmManeuver('fork', 'leftish')).toBeUndefined();
  });
});

describe('guidanceOn', () => {
  it('clamps offsets into the path and sorts the steps', () => {
    const points = road(3);
    const length = pathOffsets(points)[2];
    const guidance = guidanceOn(points, 'fixture', [
      { atMeters: length + 50, maneuver: 'arrive', road: null },
      { atMeters: -3, maneuver: 'depart', road: null },
      { atMeters: 100, maneuver: 'turn_left', road: 'J Street' },
    ]);
    expect(guidance).toEqual({
      source: 'fixture',
      lengthMeters: length,
      steps: [
        { atMeters: 0, maneuver: 'depart', road: null },
        { atMeters: 100, maneuver: 'turn_left', road: 'J Street' },
        { atMeters: length, maneuver: 'arrive', road: null },
      ],
    });
  });

  it('is null on a path with no length or an offset that is not a number', () => {
    expect(guidanceOn([road(1)[0], road(1)[0]], 'fixture', [])).toBeNull();
    expect(
      guidanceOn(road(3), 'fixture', [
        { atMeters: NaN, maneuver: 'depart', road: null },
      ]),
    ).toBeNull();
  });
});

describe('remeasureGuidance', () => {
  it('lands a step at a kept point exactly on it, and copies only the wire fields', () => {
    const points = road(5);
    const full = pathOffsets(points);
    const kept = [0, 2, 4];
    const thinned = pathOffsets(kept.map(i => points[i]));
    const guidance = {
      source: 'tomtom',
      lengthMeters: full[4],
      steps: [
        { atMeters: 0, maneuver: 'depart', road: null, secret: 'x' },
        { atMeters: full[2], maneuver: 'turn_right', road: 'US-50' },
        { atMeters: full[4], maneuver: 'arrive', road: null },
      ],
      apiKey: 'SECRET',
    } as unknown as RouteGuidance;
    expect(remeasureGuidance(guidance, points, kept)).toEqual({
      source: 'tomtom',
      lengthMeters: thinned[2],
      steps: [
        { atMeters: 0, maneuver: 'depart', road: null },
        { atMeters: thinned[1], maneuver: 'turn_right', road: 'US-50' },
        { atMeters: thinned[2], maneuver: 'arrive', road: null },
      ],
    });
  });

  it('is null when an index is not the path’s', () => {
    const guidance = guidanceOn(road(3), 'osrm', [])!;
    expect(remeasureGuidance(guidance, road(3), [0, 7])).toBeNull();
  });
});

// TomTom ---------------------------------------------------------------------

const tomTomPoints = road(5);
const tomTomOffsets = pathOffsets(tomTomPoints);

function tomTomBody(guidance?: unknown) {
  return {
    routes: [
      {
        summary: {
          lengthInMeters: 4000,
          travelTimeInSeconds: 300,
          noTrafficTravelTimeInSeconds: 280,
        },
        legs: [
          {
            points: tomTomPoints.map(p => ({
              latitude: p.lat,
              longitude: p.lng,
            })),
          },
        ],
        sections: [
          { sectionType: 'TRAVEL_MODE', startPointIndex: 0, endPointIndex: 4 },
        ],
        ...(guidance === undefined ? {} : { guidance }),
      },
    ],
  };
}

function tomTom(guidance?: unknown) {
  const urls: string[] = [];
  const fetchFn: FetchLike = async url => {
    urls.push(url);
    return { ok: true, status: 200, json: async () => tomTomBody(guidance) };
  };
  const client = new TomTomClient('KEY', fetchFn, {
    minIntervalMs: 0,
    sleep: async () => undefined,
  });
  return { client, urls };
}

describe('TomTom guidance', () => {
  const instructions = [
    {
      routeOffsetInMeters: 0,
      pointIndex: 0,
      maneuver: 'DEPART',
      street: 'J St',
    },
    {
      routeOffsetInMeters: 900,
      pointIndex: 1,
      maneuver: 'TURN_LEFT',
      roadNumbers: [' ', 'SR-99'],
      street: 'Broadway',
    },
    {
      routeOffsetInMeters: 1800,
      pointIndex: 2,
      maneuver: 'WAYPOINT_REACHED',
    },
    {
      routeOffsetInMeters: 2000,
      pointIndex: 2,
      maneuver: 'TAKE_EXIT',
      turnAngleInDecimalDegrees: -20,
      roadNumbers: [],
      street: '  Folsom Blvd ',
    },
    {
      routeOffsetInMeters: 3000,
      pointIndex: 3,
      maneuver: 'BEAR_RIGHT',
      street: '   ',
    },
    { routeOffsetInMeters: 4000, pointIndex: 4, maneuver: 'ARRIVE_RIGHT' },
  ];

  it('asks for coded instructions only for a route for now', async () => {
    const { client, urls } = tomTom({ instructions });
    await client.route(route);
    await client.route(route, new Date('2026-10-21T14:00:00Z'));
    expect(new URL(urls[0]).searchParams.get('instructionsType')).toBe('coded');
    expect(new URL(urls[1]).searchParams.has('instructionsType')).toBe(false);
  });

  it('reads several maneuvers, placed at their points, with their roads', async () => {
    const { client } = tomTom({ instructions });
    const path = await new TomTomPathProvider(client).getPath(route);
    expect(path.guidance).toEqual({
      source: 'tomtom',
      lengthMeters: tomTomOffsets[4],
      steps: [
        { atMeters: 0, maneuver: 'depart', road: 'J St' },
        { atMeters: tomTomOffsets[1], maneuver: 'turn_left', road: 'SR-99' },
        {
          atMeters: tomTomOffsets[2],
          maneuver: 'ramp_left',
          road: 'Folsom Blvd',
        },
        { atMeters: tomTomOffsets[3], maneuver: 'slight_right', road: null },
        { atMeters: tomTomOffsets[4], maneuver: 'arrive', road: null },
      ],
    });
  });

  it('scales the route offset onto the path when there is no point index', async () => {
    const { client } = tomTom({
      instructions: [
        { routeOffsetInMeters: 0, maneuver: 'DEPART' },
        { routeOffsetInMeters: 1000, pointIndex: 99, maneuver: 'TURN_RIGHT' },
        { routeOffsetInMeters: 4000, maneuver: 'ARRIVE' },
      ],
    });
    const { guidance } = await client.route(route);
    expect(guidance?.steps.map(s => s.maneuver)).toEqual([
      'depart',
      'turn_right',
      'arrive',
    ]);
    expect(guidance?.steps[1].atMeters).toBeCloseTo(tomTomOffsets[4] / 4, 6);
    expect(guidance?.steps[2].atMeters).toBeCloseTo(tomTomOffsets[4], 6);
  });

  it('drops the whole guidance for an unknown code, never one step', async () => {
    const { client } = tomTom({
      instructions: [
        ...instructions.slice(0, 2),
        { routeOffsetInMeters: 2500, pointIndex: 2, maneuver: 'TAKE_FERRY' },
        ...instructions.slice(3),
      ],
    });
    expect((await client.route(route)).guidance).toBeUndefined();
    expect(
      (await new TomTomPathProvider(client).getPath(route)).guidance,
    ).toBeNull();
  });

  it.each([
    ['missing', undefined],
    ['not an object', 'turn left'],
    ['without instructions', {}],
    ['with an empty list', { instructions: [] }],
    ['with an instruction that is not an object', { instructions: [null] }],
    [
      'with an instruction without a code',
      { instructions: [{ pointIndex: 0 }] },
    ],
    [
      'with an instruction that cannot be placed',
      { instructions: [{ maneuver: 'DEPART' }] },
    ],
  ])(
    'is null when TomTom’s guidance is %s, and the route still stands',
    async (_, guidance) => {
      const { client } = tomTom(guidance);
      const path = await new TomTomPathProvider(client).getPath(route);
      expect(path.points).toHaveLength(5);
      expect(path.guidance).toBeNull();
    },
  );

  it('reads no guidance from a prediction', async () => {
    const { client } = tomTom({ instructions });
    const predicted = await client.route(
      route,
      new Date('2026-10-21T14:00:00Z'),
    );
    expect(predicted.guidance).toBeUndefined();
  });
});

// OSRM -----------------------------------------------------------------------

const osrmPoints = road(4);
const osrmOffsets = pathOffsets(osrmPoints);

function osrmBody(steps: unknown, distance = 3000) {
  return {
    code: 'Ok',
    routes: [
      {
        distance,
        duration: 240,
        geometry: { coordinates: osrmPoints.map(p => [p.lng, p.lat]) },
        legs: [{ steps }],
      },
    ],
  };
}

const osrmSteps = [
  { distance: 1000, name: 'J Street', maneuver: { type: 'depart' } },
  {
    distance: 500,
    name: 'El Dorado Freeway',
    ref: 'US 50',
    maneuver: { type: 'on ramp', modifier: 'slight left' },
  },
  {
    distance: 1500,
    name: '',
    maneuver: { type: 'turn', modifier: 'sharp right' },
  },
  { distance: 0, name: 'Home Ave', maneuver: { type: 'arrive' } },
];

describe('OSRM guidance', () => {
  it('asks for steps and places each maneuver where its step starts', async () => {
    const urls: string[] = [];
    const provider = new OsrmPathProvider('http://osrm.test', async url => {
      urls.push(url);
      return { ok: true, status: 200, json: async () => osrmBody(osrmSteps) };
    });
    const path = await provider.getPath(route);
    expect(new URL(urls[0]).searchParams.get('steps')).toBe('true');
    const length = osrmOffsets[3];
    const scale = length / 3000;
    expect(path.guidance).toEqual({
      source: 'osrm',
      lengthMeters: length,
      steps: [
        { atMeters: 0, maneuver: 'depart', road: 'J Street' },
        { atMeters: 1000 * scale, maneuver: 'ramp_left', road: 'US 50' },
        { atMeters: 1500 * scale, maneuver: 'sharp_right', road: null },
        { atMeters: length, maneuver: 'arrive', road: 'Home Ave' },
      ],
    });
  });

  it.each([
    [
      'an unknown maneuver',
      [...osrmSteps, { distance: 0, maneuver: { type: 'jump' } }],
    ],
    ['a turn with no direction', [{ distance: 0, maneuver: { type: 'turn' } }]],
    [
      'a ramp with no side',
      [...osrmSteps, { distance: 0, maneuver: { type: 'off ramp' } }],
    ],
    [
      'a fork with no side',
      [{ distance: 0, maneuver: { type: 'fork', modifier: 'uturn' } }],
    ],
    ['a step without a distance', [{ maneuver: { type: 'depart' } }]],
    ['a step without a maneuver', [{ distance: 10 }]],
    ['no steps', []],
    ['steps that are not a list', 'none'],
  ])('is null for %s', (_, steps) => {
    expect(osrmGuidance([{ steps }], 3000, osrmPoints)).toBeNull();
  });

  it('is null without legs or a route length', () => {
    expect(osrmGuidance(undefined, 3000, osrmPoints)).toBeNull();
    expect(osrmGuidance([{ steps: osrmSteps }], 0, osrmPoints)).toBeNull();
  });
});

describe('FallbackPathProvider and guidance', () => {
  it('keeps the fallback router’s guidance while its congestion is unknown', async () => {
    const guidance = guidanceOn(road(3), 'osrm', [
      { atMeters: 0, maneuver: 'depart', road: null },
    ]);
    const failing: RoutePathProvider = {
      getPath: async () => {
        throw new Error('down');
      },
    };
    const fallback: RoutePathProvider = {
      getPath: async (): Promise<RoutePath> => ({
        points: road(3),
        distanceMiles: 1.2,
        source: 'osrm',
        congestion: null,
        guidance,
      }),
    };
    const path = await new FallbackPathProvider(failing, fallback).getPath(
      route,
    );
    expect(path.fallback).toBe(true);
    expect(path.congestion).toBeNull();
    expect(path.guidance).toEqual(guidance);
  });
});
