import {
  attributeDelay,
  compassDirection,
  congestionKind,
  congestionSeverity,
  CongestionZone,
  displayRoadName,
  isRoadNumber,
  MERGE_GAP_METERS,
  MIN_DIRECTION_METERS,
  MIN_MINOR_DELAY_SECONDS,
  MIN_STRETCH_METERS,
  MinorStretch,
  pathOffsets,
  pointAtOffset,
  remeasureCongestion,
  resolveZones,
  roadName,
  RouteCongestion,
  routeCongestion,
  RouteSections,
  zoneId,
} from '../congestion';
import {
  HEAVY_DELAY_MINUTES,
  MODERATE_DELAY_MINUTES,
  TrafficLevel,
  trafficLevel,
  TrafficReading,
} from '../traffic';
import { LatLng } from '../types';

const NOW = new Date('2026-12-04T15:00:00.000Z');
const LAT = 38.5;
const START: LatLng = { lat: LAT, lng: -121.5 };
const METERS_PER_DEG_LAT = 110_574;
const METERS_PER_DEG_LNG = 111_320 * Math.cos((LAT * Math.PI) / 180);

/** The place so many meters east and north of the start. */
const at = (east: number, north = 0): LatLng => ({
  lat: LAT + north / METERS_PER_DEG_LAT,
  lng: START.lng + east / METERS_PER_DEG_LNG,
});

/** A path heading due east, a point every `step` meters. */
const eastward = (count: number, step = 100): LatLng[] =>
  Array.from({ length: count }, (_, i) => at(i * step));

/** A zone with only what a test cares about filled in. */
const zone = (
  startMeters: number,
  endMeters: number,
  rest: Partial<CongestionZone> = {},
): CongestionZone => ({
  id: `z${startMeters}`,
  startMeters,
  endMeters,
  severity: 'moderate',
  delaySeconds: null,
  roadName: null,
  direction: null,
  kind: 'jam',
  ...rest,
});

/** Where each zone runs, with its severity, for a compact comparison. */
const spans = (zones: CongestionZone[]) =>
  zones.map(z => [z.startMeters, z.endMeters, z.severity]);

describe('congestionSeverity', () => {
  it('uses the whole-route delay thresholds', () => {
    expect(HEAVY_DELAY_MINUTES).toBe(10);
    expect(MODERATE_DELAY_MINUTES).toBe(4);
  });

  it.each([
    // [magnitude, category, delay in seconds, severity]
    [0, 'JAM', 0, null],
    [1, 'JAM', 60, null],
    [1, 'JAM', 239, null],
    [1, 'JAM', 240, 'moderate'],
    [0, 'OTHER', 599, 'moderate'],
    [2, 'JAM', undefined, 'moderate'],
    [2, 'ROAD_WORK', 0, 'moderate'],
    [2, 'JAM', 599, 'moderate'],
    [1, 'JAM', 600, 'heavy'],
    [2, 'JAM', 600, 'heavy'],
    [3, 'JAM', 0, 'heavy'],
    [3, 'JAM', undefined, 'heavy'],
    [4, 'OTHER', undefined, 'heavy'],
    [0, 'ROAD_CLOSURE', 0, 'heavy'],
    [undefined, 'ROAD_CLOSURE', undefined, 'heavy'],
    [undefined, 'ROAD_WORK', undefined, null],
    [undefined, undefined, undefined, null],
    [undefined, undefined, null, null],
    [undefined, undefined, NaN, null],
    [undefined, undefined, Infinity, null],
    // Whole seconds, as the whole-route level is graded.
    [undefined, undefined, 239.6, 'moderate'],
    [undefined, undefined, 239.4, null],
    [5, 'JAM', 0, null],
  ] as Array<[number | undefined, string | undefined, number | null | undefined, string | null]>)(
    'grades magnitude %p, category %p, delay %p s as %p',
    (magnitudeOfDelay, simpleCategory, delaySeconds, severity) => {
      expect(
        congestionSeverity({ magnitudeOfDelay, simpleCategory, delaySeconds }),
      ).toBe(severity);
    },
  );
});

describe('congestionKind', () => {
  it.each([
    ['JAM', 'jam'],
    ['ROAD_WORK', 'road_work'],
    ['ROAD_CLOSURE', 'closure'],
    ['OTHER', 'other'],
    ['SOMETHING_NEW', 'other'],
    [undefined, 'other'],
  ])('reads %p as %p', (category, kind) => {
    expect(congestionKind(category)).toBe(kind);
  });
});

describe('compassDirection', () => {
  it.each([
    [0, 1000, 'north'],
    [1000, 0, 'east'],
    [0, -1000, 'south'],
    [-1000, 0, 'west'],
    // The nearest quarter: 40 degrees is still north, 50 is east.
    [839, 1000, 'north'],
    [1000, 839, 'east'],
    [1000, -839, 'east'],
    [839, -1000, 'south'],
    [-839, -1000, 'south'],
    [-1000, -839, 'west'],
    [-1000, 839, 'west'],
    [-839, 1000, 'north'],
  ])('reads %p m east and %p m north as %p', (east, north, direction) => {
    expect(compassDirection(START, at(east, north))).toBe(direction);
  });

  it('gives none for two points too close to tell', () => {
    expect(MIN_DIRECTION_METERS).toBe(30);
    expect(compassDirection(START, START)).toBeNull();
    expect(compassDirection(START, at(29.5))).toBeNull();
    expect(compassDirection(START, at(30.5))).toBe('east');
    expect(compassDirection(START, { lat: NaN, lng: 0 })).toBeNull();
  });
});

describe('road names', () => {
  it.each([
    ['I-80', true],
    ['US-50', true],
    ['CA-99', true],
    ['SR-51', true],
    ['Business 80', true],
    ['I 5', true],
    ['US-99E', true],
    ['Highway 50', true],
    ['  US-50  ', true],
    ['J Street', false],
    ['16th Street', false],
    ['Capital City Freeway', false],
    ['Avenue E', false],
    ['', false],
  ])('%p is a road number: %p', (text, numbered) => {
    expect(isRoadNumber(text)).toBe(numbered);
  });

  it('prefers the first road number to the street name', () => {
    expect(roadName(['I-80', 'US-50'], 'Capital City Freeway')).toEqual({
      base: 'I-80',
      numbered: true,
      signed: null,
    });
    expect(roadName([], 'J Street')).toEqual({
      base: 'J Street',
      numbered: false,
      signed: null,
    });
    expect(roadName(['', '  '], '  Folsom   Blvd ')?.base).toBe('Folsom Blvd');
  });

  it('has no name for a road with neither', () => {
    expect(roadName()).toBeNull();
    expect(roadName([], undefined)).toBeNull();
    expect(roadName([''], '   ')).toBeNull();
  });

  it.each([
    [['US-50'], undefined, 'east', 'US-50 East'],
    [['I-80'], undefined, 'east', 'I-80 East'],
    [['CA-99'], undefined, 'south', 'CA-99 South'],
    [['SR-51'], undefined, 'north', 'SR-51 North'],
    [['Business 80'], undefined, 'west', 'Business 80 West'],
    // A street never gets a direction.
    [[], 'J Street', 'east', 'J Street'],
    [[], 'Avenue E', 'north', 'Avenue E'],
    // A street that is named by its number is a numbered road.
    [[], 'US-50', 'west', 'US-50 West'],
    // No direction to give: the bare number.
    [['US-50'], undefined, null, 'US-50'],
  ] as Array<[string[], string | undefined, 'north' | 'east' | 'south' | 'west' | null, string]>)(
    'shows %p / %p heading %p as %p',
    (numbers, street, travel, shown) => {
      expect(displayRoadName(roadName(numbers, street)!, travel)).toBe(shown);
    },
  );

  it("writes out the direction in TomTom's own label once, not twice", () => {
    const signed = roadName(['I-80 E'])!;
    expect(signed).toEqual({ base: 'I-80', numbered: true, signed: 'east' });
    expect(displayRoadName(signed, 'east')).toBe('I-80 East');
    // The label says what the signs say, whichever way the road bends here.
    expect(displayRoadName(signed, 'north')).toBe('I-80 East');
    expect(displayRoadName(signed, null)).toBe('I-80 East');
    expect(displayRoadName(roadName(['US-50 W'])!, 'west')).toBe('US-50 West');
    expect(displayRoadName(roadName(['CA-99 S'])!, null)).toBe('CA-99 South');
    expect(displayRoadName(roadName(['SR-51 N'])!, null)).toBe('SR-51 North');
    expect(displayRoadName(roadName(['I-80 East'])!, 'east')).toBe('I-80 East');
    expect(displayRoadName(roadName(['Business 80 E'])!, null)).toBe(
      'Business 80 East',
    );
  });
});

describe('zoneId', () => {
  it("is the traffic service's id when it gives one", () => {
    expect(zoneId('jam', 100, 200, 'TTL-123')).toBe('TTL-123');
  });

  it('is otherwise made from the kind and the rounded offsets', () => {
    expect(zoneId('jam', 1999.6, 3500.4)).toBe('jam-2000-3500');
    expect(zoneId('closure', 0, 10, '')).toBe('closure-0-10');
    expect(zoneId('road_work', 5, 6, undefined)).toBe('road_work-5-6');
  });
});

describe('resolveZones', () => {
  it('sorts zones by where they start', () => {
    const out = resolveZones([
      zone(5000, 6000),
      zone(0, 1000),
      zone(2500, 3000, { severity: 'heavy' }),
    ]);
    expect(spans(out)).toEqual([
      [0, 1000, 'moderate'],
      [2500, 3000, 'heavy'],
      [5000, 6000, 'moderate'],
    ]);
  });

  it('joins touching and overlapping zones of the same severity', () => {
    const out = resolveZones([
      zone(0, 1000, { id: 'a', delaySeconds: 300, roadName: 'US-50 East' }),
      zone(1000, 1800, { id: 'b', delaySeconds: 120, roadName: 'J Street' }),
      zone(1500, 2500, { id: 'c' }),
    ]);
    expect(out).toEqual([
      zone(0, 2500, { id: 'a', delaySeconds: 420, roadName: 'US-50 East' }),
    ]);
  });

  it('joins zones up to 150 m apart and no farther', () => {
    expect(MERGE_GAP_METERS).toBe(150);
    expect(spans(resolveZones([zone(0, 1000), zone(1150, 2000)]))).toEqual([
      [0, 2000, 'moderate'],
    ]);
    expect(spans(resolveZones([zone(0, 1000), zone(1151, 2000)]))).toEqual([
      [0, 1000, 'moderate'],
      [1151, 2000, 'moderate'],
    ]);
  });

  it('keeps a zone that lies inside another of the same severity inside it', () => {
    expect(
      spans(
        resolveZones([
          zone(0, 5000, { severity: 'heavy' }),
          zone(1000, 2000, { severity: 'heavy' }),
        ]),
      ),
    ).toEqual([[0, 5000, 'heavy']]);
  });

  it('adds delays, and has none only when neither zone has one', () => {
    const joined = (first: number | null, second: number | null) =>
      resolveZones([
        zone(0, 100, { delaySeconds: first }),
        zone(100, 200, { delaySeconds: second }),
      ])[0].delaySeconds;
    expect(joined(null, null)).toBeNull();
    expect(joined(60, null)).toBe(60);
    expect(joined(null, 90)).toBe(90);
    expect(joined(60, 90)).toBe(150);
  });

  it('grades a joined zone again on its summed delay', () => {
    // Two moderate stretches of one jam, six minutes each: twelve in all.
    expect(
      resolveZones([
        zone(0, 1000, { id: 'a', delaySeconds: 360 }),
        zone(1000, 2000, { id: 'b', delaySeconds: 360 }),
      ]),
    ).toEqual([
      zone(0, 2000, { id: 'a', severity: 'heavy', delaySeconds: 720 }),
    ]);
    // The same over a gap short enough to join across.
    expect(
      resolveZones([
        zone(0, 1000, { id: 'a', delaySeconds: 330 }),
        zone(1100, 2000, { id: 'b', delaySeconds: 330 }),
      ]),
    ).toEqual([
      zone(0, 2000, { id: 'a', severity: 'heavy', delaySeconds: 660 }),
    ]);
    // One second short of ten minutes is still moderate.
    expect(
      resolveZones([
        zone(0, 1000, { id: 'a', delaySeconds: 300 }),
        zone(1000, 2000, { id: 'b', delaySeconds: 299 }),
      ]),
    ).toEqual([zone(0, 2000, { id: 'a', delaySeconds: 599 })]);
    // However the jam was cut up, the whole chain is graded, not its start.
    expect(
      resolveZones([
        zone(0, 1000, { id: 'a', delaySeconds: 300 }),
        zone(1000, 2000, { id: 'b', delaySeconds: 300 }),
        zone(2000, 3000, { id: 'c', delaySeconds: 60 }),
      ]),
    ).toEqual([
      zone(0, 3000, { id: 'a', severity: 'heavy', delaySeconds: 660 }),
    ]);
  });

  it('treats a zone it graded heavy as any other heavy zone', () => {
    const jam = [
      zone(0, 1000, { id: 'a', delaySeconds: 300 }),
      zone(1000, 2000, { id: 'b', delaySeconds: 300 }),
    ];
    const asHeavy = zone(0, 2000, {
      id: 'a',
      severity: 'heavy',
      delaySeconds: 600,
    });
    // A heavy zone 100 m on, and a moderate one that overlaps the far end.
    const rest = [
      zone(2100, 3000, { id: 'h', severity: 'heavy', delaySeconds: 700 }),
      zone(2900, 4000, { id: 'm', delaySeconds: 110 }),
    ];
    const out = resolveZones([...jam, ...rest]);
    expect(out).toEqual(resolveZones([asHeavy, ...rest]));
    expect(out).toEqual([
      zone(0, 3000, { id: 'a', severity: 'heavy', delaySeconds: 1300 }),
      zone(3000, 4000, { id: 'm', delaySeconds: 100 }),
    ]);
  });

  it('leaves a zone that was given as heavy heavy, whatever its delay', () => {
    expect(
      resolveZones([zone(0, 1000, { severity: 'heavy', delaySeconds: 30 })]),
    ).toEqual([zone(0, 1000, { severity: 'heavy', delaySeconds: 30 })]);
  });

  it('keeps the first road name there is, with its direction', () => {
    const [named] = resolveZones([
      zone(0, 100, { direction: 'north' }),
      zone(100, 200, { roadName: 'I-80 East', direction: 'east' }),
      zone(200, 300, { roadName: 'J Street', direction: 'south' }),
    ]);
    expect(named.roadName).toBe('I-80 East');
    expect(named.direction).toBe('east');

    const [unnamed] = resolveZones([
      zone(0, 100),
      zone(100, 200, { direction: 'west' }),
    ]);
    expect(unnamed.roadName).toBeNull();
    expect(unnamed.direction).toBe('west');
  });

  it('calls a closure joined to anything else a closure', () => {
    const [joined] = resolveZones([
      zone(0, 100, { severity: 'heavy', kind: 'jam' }),
      zone(100, 200, { severity: 'heavy', kind: 'closure' }),
    ]);
    expect(joined.kind).toBe('closure');
    const [works] = resolveZones([
      zone(0, 100, { kind: 'road_work' }),
      zone(100, 200, { kind: 'jam' }),
    ]);
    expect(works.kind).toBe('road_work');
  });

  it('trims a moderate zone back from a heavy one that overlaps it', () => {
    const out = resolveZones([
      zone(0, 1000, { id: 'm', delaySeconds: 300 }),
      zone(800, 1200, { id: 'h', severity: 'heavy', delaySeconds: 700 }),
    ]);
    expect(out).toEqual([
      // 800 of its 1000 m are left, and so is that share of its delay.
      zone(0, 800, { id: 'm', delaySeconds: 240 }),
      zone(800, 1200, { id: 'h', severity: 'heavy', delaySeconds: 700 }),
    ]);

    const after = resolveZones([
      zone(0, 500, { id: 'h', severity: 'heavy' }),
      zone(300, 1300, { id: 'm' }),
    ]);
    expect(spans(after)).toEqual([
      [0, 500, 'heavy'],
      [500, 1300, 'moderate'],
    ]);
  });

  it('splits a moderate zone around a heavy one inside it', () => {
    const out = resolveZones([
      zone(0, 1000, { id: 'm', delaySeconds: 300, roadName: 'US-50 East' }),
      zone(400, 600, { id: 'h', severity: 'heavy', delaySeconds: 900 }),
    ]);
    expect(out).toEqual([
      zone(0, 400, { id: 'm', delaySeconds: 120, roadName: 'US-50 East' }),
      zone(400, 600, { id: 'h', severity: 'heavy', delaySeconds: 900 }),
      // The second piece of the same zone cannot share its id.
      zone(600, 1000, { id: 'm~2', delaySeconds: 120, roadName: 'US-50 East' }),
    ]);
    // The pieces never report more delay than the whole zone did.
    const pieces = out.filter(z => z.severity === 'moderate');
    expect(
      pieces.reduce((sum, z) => sum + (z.delaySeconds ?? 0), 0),
    ).toBeLessThanOrEqual(300);
  });

  it('keeps a split zone without a delay without one', () => {
    const out = resolveZones([
      zone(0, 1000, { id: 'm' }),
      zone(400, 600, { id: 'h', severity: 'heavy' }),
    ]);
    expect(out.map(z => z.delaySeconds)).toEqual([null, null, null]);
  });

  it('drops a moderate zone a heavy one covers whole', () => {
    const out = resolveZones([
      zone(200, 300, { id: 'm' }),
      zone(0, 1000, { id: 'h', severity: 'heavy' }),
    ]);
    expect(out.map(z => z.id)).toEqual(['h']);
  });

  it('does not join moderate zones across a heavy one', () => {
    const out = resolveZones([
      zone(0, 100, { id: 'a' }),
      zone(100, 200, { id: 'h', severity: 'heavy' }),
      zone(200, 300, { id: 'b' }),
    ]);
    expect(out.map(z => [z.id, z.startMeters, z.endMeters])).toEqual([
      ['a', 0, 100],
      ['h', 100, 200],
      ['b', 200, 300],
    ]);
  });

  it('joins heavy zones over a short gap and gives them what lay between', () => {
    const out = resolveZones([
      zone(0, 1000, { id: 'h1', severity: 'heavy' }),
      zone(1100, 2000, { id: 'h2', severity: 'heavy' }),
      zone(1020, 1080, { id: 'm' }),
    ]);
    expect(out.map(z => [z.id, z.startMeters, z.endMeters])).toEqual([
      ['h1', 0, 2000],
    ]);
  });

  it('drops zones and pieces shorter than a meter', () => {
    expect(MIN_STRETCH_METERS).toBe(1);
    expect(resolveZones([zone(10, 10.9), zone(50, 50), zone(70, 60)])).toEqual(
      [],
    );
    const out = resolveZones([
      zone(0, 100, { id: 'm' }),
      zone(0.5, 99.5, { id: 'h', severity: 'heavy' }),
    ]);
    expect(out.map(z => z.id)).toEqual(['h']);
    expect(spans(resolveZones([zone(10, 11)]))).toEqual([[10, 11, 'moderate']]);
  });

  it('never uses an id twice', () => {
    const out = resolveZones([
      zone(0, 100, { id: 'same' }),
      zone(1000, 1100, { id: 'same' }),
      zone(2000, 2100, { id: 'same' }),
      zone(3000, 3100, { id: 'same~2' }),
    ]);
    expect(out.map(z => z.id)).toEqual([
      'same',
      'same~2',
      'same~3',
      'same~2~2',
    ]);
  });

  it('does not change the zones it was given', () => {
    const given = [zone(0, 1000, { id: 'm', delaySeconds: 300 })];
    const copy = JSON.parse(JSON.stringify(given));
    resolveZones([...given, zone(400, 600, { id: 'h', severity: 'heavy' })]);
    expect(given).toEqual(copy);
  });

  it('always answers sorted zones that do not overlap, whatever it is given', () => {
    // A small repeatable generator: no test depends on the machine's dice.
    let seed = 20261204;
    const random = () => {
      seed = (seed * 1664525 + 1013904223) % 4294967296;
      return seed / 4294967296;
    };
    for (let round = 0; round < 200; round++) {
      const given = Array.from({ length: 1 + Math.floor(random() * 8) }, () => {
        const start = Math.floor(random() * 5000);
        return zone(start, start + Math.floor(random() * 1500), {
          id: `e${Math.floor(random() * 4)}`,
          severity: random() < 0.4 ? 'heavy' : 'moderate',
          delaySeconds: random() < 0.5 ? null : Math.floor(random() * 900),
        });
      });
      const out = resolveZones(given);
      expect(new Set(out.map(z => z.id)).size).toBe(out.length);
      out.forEach((z, i) => {
        expect(z.endMeters - z.startMeters).toBeGreaterThanOrEqual(1);
        // A zone with ten minutes of delay or more is never sent as moderate.
        if (z.severity === 'moderate') {
          expect(z.delaySeconds ?? 0).toBeLessThan(HEAVY_DELAY_MINUTES * 60);
        }
        if (i > 0) {
          expect(z.startMeters).toBeGreaterThanOrEqual(out[i - 1].endMeters);
          // Neighbours of one severity that close would have been joined.
          if (z.severity === out[i - 1].severity) {
            expect(z.startMeters - out[i - 1].endMeters).toBeGreaterThan(150);
          }
        }
      });
      // Every heavy meter given is still heavy.
      for (const g of given.filter(z => z.severity === 'heavy')) {
        if (g.endMeters - g.startMeters >= 1) {
          expect(
            out.some(
              z =>
                z.severity === 'heavy' &&
                z.startMeters <= g.startMeters &&
                z.endMeters >= g.endMeters,
            ),
          ).toBe(true);
        }
      }
    }
  });
});

describe('pathOffsets and pointAtOffset', () => {
  it('measures a path from its first point', () => {
    const offsets = pathOffsets(eastward(5, 250));
    expect(offsets).toHaveLength(5);
    offsets.forEach((meters, i) => expect(meters).toBeCloseTo(i * 250, 6));
    expect(pathOffsets([])).toEqual([]);
    expect(pathOffsets([START])).toEqual([0]);
  });

  it('finds the place a distance along a path', () => {
    const points = eastward(5, 250);
    const offsets = pathOffsets(points);
    expect(pointAtOffset(points, offsets, 0)).toEqual(points[0]);
    expect(pointAtOffset(points, offsets, -5)).toEqual(points[0]);
    expect(pointAtOffset(points, offsets, 5000)).toEqual(points[4]);
    const middle = pointAtOffset(points, offsets, 375);
    expect(middle.lat).toBeCloseTo(LAT, 9);
    expect(middle.lng).toBeCloseTo(at(375).lng, 9);
    expect(pointAtOffset([START], [0], 10)).toEqual(START);
  });
});

describe('routeCongestion', () => {
  // 10 km heading east, a point every 100 m.
  const path = eastward(101);
  const clear: RouteSections = { traffic: [], roads: [] };
  const jam = (
    startPointIndex: number,
    endPointIndex: number,
    rest: object = {},
  ) => ({
    startPointIndex,
    endPointIndex,
    simpleCategory: 'JAM',
    magnitudeOfDelay: 2,
    ...rest,
  });
  const read = (sections: RouteSections | null | undefined, points = path) =>
    routeCongestion(points, sections, NOW, 'tomtom');

  it('is unknown when the service said nothing about stretches', () => {
    expect(read(undefined)).toBeNull();
    expect(read(null)).toBeNull();
  });

  it('is confirmed clear, not unknown, when it reported no traffic', () => {
    const congestion = read(clear)!;
    expect(congestion.checkedAt).toBe(NOW.toISOString());
    expect(congestion.source).toBe('tomtom');
    expect(congestion.lengthMeters).toBeCloseTo(10_000, 6);
    expect(congestion.zones).toEqual([]);
    expect(congestion.roads).toEqual([]);
  });

  it('is unknown for a path with nothing to measure along', () => {
    expect(read(clear, [])).toBeNull();
    expect(read(clear, [START])).toBeNull();
    expect(read(clear, [START, START, START])).toBeNull();
    expect(read(clear, [START, { lat: NaN, lng: NaN }])).toBeNull();
  });

  it('is unknown when the time it was read is not a time', () => {
    expect(
      routeCongestion(path, clear, new Date('never'), 'tomtom'),
    ).toBeNull();
  });

  it('labels made-up data as the fixture', () => {
    expect(routeCongestion(path, clear, NOW, 'fixture')?.source).toBe(
      'fixture',
    );
  });

  it('turns point indexes into meters along the path, with the road and direction', () => {
    const congestion = read({
      traffic: [jam(20, 35, { delaySeconds: 360, eventId: 'TTL-7' })],
      roads: [
        {
          startPointIndex: 0,
          endPointIndex: 50,
          importance: 0,
          roadNumbers: ['US-50'],
        },
        {
          startPointIndex: 50,
          endPointIndex: 100,
          importance: 1,
          roadNumbers: [],
          streetName: 'J Street',
        },
      ],
    })!;
    expect(congestion.zones).toHaveLength(1);
    const [zone1] = congestion.zones;
    expect(zone1).toEqual({
      id: 'TTL-7',
      startMeters: expect.closeTo(2000, 6),
      endMeters: expect.closeTo(3500, 6),
      severity: 'moderate',
      delaySeconds: 360,
      roadName: 'US-50 East',
      direction: 'east',
      kind: 'jam',
    });
    expect(congestion.roads).toEqual([
      {
        startMeters: 0,
        endMeters: expect.closeTo(5000, 6),
        name: 'US-50 East',
      },
      {
        startMeters: expect.closeTo(5000, 6),
        endMeters: expect.closeTo(10_000, 6),
        name: 'J Street',
      },
    ]);
  });

  it('makes an id from the kind and offsets when the service gives none', () => {
    expect(read({ traffic: [jam(20, 35)], roads: [] })!.zones[0].id).toBe(
      'jam-2000-3500',
    );
  });

  it('grades each stretch, and leaves out the ones too light to be a zone', () => {
    const congestion = read({
      traffic: [
        jam(0, 10, { magnitudeOfDelay: 1, delaySeconds: 60 }),
        jam(20, 30, { magnitudeOfDelay: 1, delaySeconds: 240 }),
        jam(40, 50, { magnitudeOfDelay: 3 }),
        {
          startPointIndex: 60,
          endPointIndex: 70,
          simpleCategory: 'ROAD_CLOSURE',
          magnitudeOfDelay: 4,
        },
        {
          startPointIndex: 80,
          endPointIndex: 90,
          simpleCategory: 'ROAD_WORK',
          magnitudeOfDelay: 0,
          delaySeconds: 700,
        },
      ],
      roads: [],
    })!;
    expect(
      congestion.zones.map(z => [
        Math.round(z.startMeters),
        z.severity,
        z.kind,
        z.delaySeconds,
      ]),
    ).toEqual([
      [2000, 'moderate', 'jam', 240],
      [4000, 'heavy', 'jam', null],
      [6000, 'heavy', 'closure', null],
      [8000, 'heavy', 'road_work', 700],
    ]);
  });

  it('reports a delay of nothing as no delay', () => {
    const [none] = read({
      traffic: [jam(20, 35, { delaySeconds: 0 })],
      roads: [],
    })!.zones;
    expect(none.delaySeconds).toBeNull();
  });

  describe('lighter stretches that add up', () => {
    const minor = (
      startPointIndex: number,
      endPointIndex: number,
      delaySeconds?: number,
      rest: object = {},
    ) =>
      jam(startPointIndex, endPointIndex, {
        magnitudeOfDelay: 1,
        delaySeconds,
        ...rest,
      });
    const zonesOf = (...traffic: object[]) =>
      read({
        traffic: traffic as RouteSections['traffic'],
        roads: [],
      })!.zones.map(z => [
        Math.round(z.startMeters),
        Math.round(z.endMeters),
        z.severity,
        z.delaySeconds,
      ]);

    it('joins touching ones and grades the whole stretch on its summed delay', () => {
      // Three and a half minutes each: ten and a half in all, which is heavy.
      expect(
        zonesOf(minor(10, 20, 210), minor(20, 30, 210), minor(30, 40, 210)),
      ).toEqual([[1000, 4000, 'heavy', 630]]);
      expect(zonesOf(minor(10, 20, 130), minor(20, 30, 130))).toEqual([
        [1000, 3000, 'moderate', 260],
      ]);
      // In whatever order the service lists them.
      expect(zonesOf(minor(20, 30, 130), minor(10, 20, 130))).toEqual([
        [1000, 3000, 'moderate', 260],
      ]);
    });

    it('is still clear when they add up to less than a moderate delay', () => {
      expect(zonesOf(minor(10, 20, 100), minor(20, 30, 100))).toEqual([]);
      expect(zonesOf(minor(10, 20, 239))).toEqual([]);
      // No delay reported is no delay to add.
      expect(zonesOf(minor(10, 20), minor(20, 30), minor(30, 40))).toEqual([]);
      expect(
        zonesOf(jam(10, 20, { magnitudeOfDelay: 0 }), minor(20, 30, 0)),
      ).toEqual([]);
    });

    it('joins them over a gap of up to 150 m and no farther', () => {
      // 100 m apart.
      expect(zonesOf(minor(10, 20, 130), minor(21, 30, 130))).toEqual([
        [1000, 3000, 'moderate', 260],
      ]);
      // 200 m apart: two light stretches, neither a zone.
      expect(zonesOf(minor(10, 20, 130), minor(22, 30, 130))).toEqual([]);
    });

    it('lets a stretch with no delay of its own carry the join', () => {
      expect(
        zonesOf(minor(10, 20, 130), minor(20, 30), minor(30, 40, 130)),
      ).toEqual([[1000, 4000, 'moderate', 260]]);
    });

    it('names the joined zone as it would any other', () => {
      const [zone1] = read({
        traffic: [
          minor(10, 20, 130, { eventId: 'TTL-1' }),
          minor(20, 30, 130, { eventId: 'TTL-2' }),
        ],
        roads: [
          {
            startPointIndex: 0,
            endPointIndex: 100,
            importance: 0,
            roadNumbers: ['US-50'],
          },
        ],
      })!.zones;
      expect(zone1).toEqual({
        id: 'TTL-1',
        startMeters: expect.closeTo(1000, 6),
        endMeters: expect.closeTo(3000, 6),
        severity: 'moderate',
        delaySeconds: 260,
        roadName: 'US-50 East',
        direction: 'east',
        kind: 'jam',
      });
    });

    it('counts two reports of one event over the same points once', () => {
      // Twice 150 s would be a moderate delay; once is not.
      expect(
        zonesOf(
          minor(10, 20, 150, { eventId: 'TTL-1' }),
          minor(10, 20, 150, { eventId: 'TTL-1' }),
        ),
      ).toEqual([]);
      // Twice 300 s would be a heavy one.
      expect(
        zonesOf(
          jam(10, 20, { delaySeconds: 300, eventId: 'TTL-2' }),
          jam(10, 20, { delaySeconds: 300, eventId: 'TTL-2' }),
        ),
      ).toEqual([[1000, 2000, 'moderate', 300]]);
      // Of two that differ, the worse one is the one kept.
      expect(
        zonesOf(
          jam(10, 20, { delaySeconds: 300, eventId: 'TTL-3' }),
          jam(10, 20, { magnitudeOfDelay: 3, eventId: 'TTL-3' }),
        ),
      ).toEqual([[1000, 2000, 'heavy', null]]);
      // Different events over the same points are two reports.
      expect(
        zonesOf(
          minor(10, 20, 150, { eventId: 'TTL-4' }),
          minor(10, 20, 150, { eventId: 'TTL-5' }),
        ),
      ).toEqual([[1000, 2000, 'moderate', 300]]);
    });

    it('grades two moderate stretches of one jam on what they add up to', () => {
      expect(
        zonesOf(
          jam(10, 20, { delaySeconds: 360 }),
          jam(20, 30, { delaySeconds: 360 }),
        ),
      ).toEqual([[1000, 3000, 'heavy', 720]]);
    });
  });

  describe('minor stretches', () => {
    const minor = (
      startPointIndex: number,
      endPointIndex: number,
      delaySeconds?: number,
      rest: object = {},
    ) =>
      jam(startPointIndex, endPointIndex, {
        magnitudeOfDelay: 1,
        delaySeconds,
        ...rest,
      });
    const ungraded = (
      startPointIndex: number,
      endPointIndex: number,
      delaySeconds?: number,
      rest: object = {},
    ) =>
      jam(startPointIndex, endPointIndex, {
        magnitudeOfDelay: 0,
        delaySeconds,
        ...rest,
      });
    const answerFor = (traffic: object[], points = path) =>
      read(
        { traffic: traffic as RouteSections['traffic'], roads: [] },
        points,
      )!;
    /** Where each minor stretch runs, to the meter, with its id and delay. */
    const minorOf = (traffic: object[], points = path) =>
      answerFor(traffic, points).minorStretches.map(m => [
        m.id,
        Math.round(m.startMeters),
        Math.round(m.endMeters),
        m.delaySeconds,
      ]);

    it('reports a stretch graded minor, with its road, direction and kind', () => {
      const congestion = read({
        traffic: [
          minor(10, 20, 90, { eventId: 'TTL-7' }),
          minor(50, 60, 60, { simpleCategory: 'ROAD_WORK' }),
        ],
        roads: [
          {
            startPointIndex: 0,
            endPointIndex: 100,
            importance: 0,
            roadNumbers: ['US-50'],
          },
        ],
      })!;
      expect(congestion.zones).toEqual([]);
      expect(congestion.minorStretches).toEqual([
        {
          id: 'TTL-7',
          startMeters: expect.closeTo(1000, 6),
          endMeters: expect.closeTo(2000, 6),
          delaySeconds: 90,
          roadName: 'US-50 East',
          direction: 'east',
          kind: 'jam',
        },
        {
          id: 'road_work-5000-6000',
          startMeters: expect.closeTo(5000, 6),
          endMeters: expect.closeTo(6000, 6),
          delaySeconds: 60,
          roadName: 'US-50 East',
          direction: 'east',
          kind: 'road_work',
        },
      ]);
      // It has no severity: it is not a zone, and no client grades it.
      expect('severity' in congestion.minorStretches[0]).toBe(false);
    });

    it('keeps a stretch graded minor with no delay, as no delay', () => {
      expect(minorOf([minor(10, 20)])).toEqual([
        ['jam-1000-2000', 1000, 2000, null],
      ]);
      // A delay of nothing is no delay.
      expect(minorOf([minor(10, 20, 0)])).toEqual([
        ['jam-1000-2000', 1000, 2000, null],
      ]);
    });

    it('keeps a stretch the service did not grade only when its delay is worth saying', () => {
      expect(MIN_MINOR_DELAY_SECONDS).toBe(30);
      expect(minorOf([ungraded(10, 20, 20)])).toEqual([]);
      expect(minorOf([ungraded(10, 20, 100)])).toEqual([
        ['jam-1000-2000', 1000, 2000, 100],
      ]);
      // Compared in whole seconds.
      expect(minorOf([ungraded(10, 20, 29.4)])).toEqual([]);
      expect(minorOf([ungraded(10, 20, 29.6)])).toEqual([
        ['jam-1000-2000', 1000, 2000, 30],
      ]);
      // With no grade given at all, the same.
      expect(
        minorOf([
          jam(10, 20, { magnitudeOfDelay: undefined, delaySeconds: 45 }),
        ]),
      ).toEqual([['jam-1000-2000', 1000, 2000, 45]]);
      // With neither a grade of minor nor a delay, there is nothing to say.
      expect(minorOf([ungraded(10, 20)])).toEqual([]);
    });

    it('adds up the delays of stretches no more than 150 m apart', () => {
      // 100 m apart: 35 s in all, which is worth saying.
      expect(minorOf([ungraded(10, 20, 15), ungraded(21, 30, 20)])).toEqual([
        ['jam-1000-2000', 1000, 3000, 35],
      ]);
      // 200 m apart: neither is.
      expect(minorOf([ungraded(10, 20, 15), ungraded(22, 30, 20)])).toEqual([]);
    });

    it('keeps stretches more than 150 m apart apart', () => {
      // A point every meter, to measure the gap closely.
      const fine = eastward(601, 1);
      expect(minorOf([minor(0, 100), minor(249, 300)], fine)).toEqual([
        ['jam-0-100', 0, 300, null],
      ]);
      expect(minorOf([minor(0, 100), minor(251, 300)], fine)).toEqual([
        ['jam-0-100', 0, 100, null],
        ['jam-251-300', 251, 300, null],
      ]);
    });

    it('counts a joined stretch as graded minor when any part of it was', () => {
      expect(minorOf([minor(10, 20), ungraded(20, 30, 10)])).toEqual([
        ['jam-1000-2000', 1000, 3000, 10],
      ]);
      expect(minorOf([ungraded(10, 20, 10), ungraded(20, 30, 10)])).toEqual([]);
    });

    it('leaves stretches that add up to a zone as the zone, and nothing more', () => {
      const congestion = answerFor([
        minor(10, 20, 130, { eventId: 'TTL-1' }),
        ungraded(20, 30),
        minor(30, 40, 130),
        minor(60, 62, 45),
      ]);
      // Exactly the zones the code before minor stretches sent.
      expect(congestion.zones).toEqual([
        {
          id: 'TTL-1',
          startMeters: 1000.0000000004565,
          endMeters: 4000.0000000005875,
          severity: 'moderate',
          delaySeconds: 260,
          roadName: null,
          direction: 'east',
          kind: 'jam',
        },
      ]);
      // Only the stretch too far away to join is a minor one.
      expect(
        congestion.minorStretches.map(m => [
          m.id,
          Math.round(m.startMeters),
          Math.round(m.endMeters),
          m.delaySeconds,
        ]),
      ).toEqual([['jam-6000-6200', 6000, 6200, 45]]);
    });

    it('lets a stretch with neither a grade nor a delay carry the join to a zone, never a minor stretch', () => {
      const congestion = answerFor([
        minor(10, 20, 130),
        ungraded(20, 30),
        ungraded(30, 40, 115),
        ungraded(70, 80),
      ]);
      // As the code before minor stretches sent it.
      expect(congestion.zones).toEqual([
        {
          id: 'jam-1000-2000',
          startMeters: 1000.0000000004565,
          endMeters: 4000.0000000005875,
          severity: 'moderate',
          delaySeconds: 245,
          roadName: null,
          direction: 'east',
          kind: 'jam',
        },
      ]);
      expect(congestion.minorStretches).toEqual([]);
    });

    describe('around zones', () => {
      it('trims one back from a heavy zone, with its share of the delay', () => {
        const congestion = answerFor([
          minor(10, 30, 120),
          jam(20, 40, { magnitudeOfDelay: 3 }),
        ]);
        expect(
          congestion.zones.map(z => [
            Math.round(z.startMeters),
            Math.round(z.endMeters),
            z.severity,
          ]),
        ).toEqual([[2000, 4000, 'heavy']]);
        expect(
          congestion.minorStretches.map(m => [
            m.id,
            Math.round(m.startMeters),
            Math.round(m.endMeters),
            m.delaySeconds,
          ]),
        ).toEqual([['jam-1000-3000', 1000, 2000, 60]]);
      });

      it('splits one around a zone inside it, the second piece with a new id', () => {
        expect(
          minorOf([
            minor(10, 40, 90, { eventId: 'TTL-5' }),
            jam(20, 30, { magnitudeOfDelay: 2 }),
          ]),
        ).toEqual([
          ['TTL-5', 1000, 2000, 30],
          ['TTL-5~2', 3000, 4000, 30],
        ]);
      });

      it('keeps a second of delay on a piece that would round to none', () => {
        expect(
          minorOf([minor(10, 40, 2), jam(11, 40, { magnitudeOfDelay: 3 })]),
        ).toEqual([['jam-1000-4000', 1000, 1100, 1]]);
      });

      it('keeps no delay as no delay on every piece', () => {
        expect(
          minorOf([minor(10, 40), jam(20, 30, { magnitudeOfDelay: 2 })]),
        ).toEqual([
          ['jam-1000-4000', 1000, 2000, null],
          ['jam-1000-4000~2', 3000, 4000, null],
        ]);
      });

      it('is cut by a zone graded heavy on its summed delay', () => {
        const congestion = answerFor([
          minor(10, 35, 100),
          jam(20, 25, { delaySeconds: 360 }),
          jam(25, 30, { delaySeconds: 360 }),
        ]);
        expect(congestion.zones.map(z => [z.severity, z.delaySeconds])).toEqual(
          [['heavy', 720]],
        );
        expect(
          congestion.minorStretches.map(m => [
            Math.round(m.startMeters),
            Math.round(m.endMeters),
            m.delaySeconds,
          ]),
        ).toEqual([
          [1000, 2000, 40],
          [3000, 3500, 20],
        ]);
      });

      it('drops a piece shorter than a meter', () => {
        // A point half a meter past the one at 1 km.
        const points = [at(0), at(1000), at(1000.5), at(2000), at(3000)];
        expect(
          minorOf(
            [minor(1, 3, 90), jam(2, 3, { magnitudeOfDelay: 3 })],
            points,
          ),
        ).toEqual([]);
        expect(
          minorOf(
            [minor(0, 3, 90), jam(2, 3, { magnitudeOfDelay: 3 })],
            points,
          ),
        ).toEqual([['jam-0-2000', 0, 1001, 45]]);
      });

      it("never takes a zone's id, and leaves the zone's id as it was", () => {
        const congestion = answerFor([
          jam(20, 30, { magnitudeOfDelay: 3, eventId: 'TTL-9' }),
          minor(50, 60, 90, { eventId: 'TTL-9' }),
        ]);
        expect(congestion.zones.map(z => z.id)).toEqual(['TTL-9']);
        expect(congestion.minorStretches.map(m => m.id)).toEqual(['TTL-9~2']);
      });
    });

    it('leaves out a minor stretch it cannot place, and still knows the rest', () => {
      const congestion = answerFor([
        minor(8, 4, 90),
        minor(150, 180, 90),
        minor(5, 5, 90),
        minor(10, 20, 90, { eventId: 'placed' }),
      ]);
      expect(congestion).not.toBeNull();
      expect(congestion.zones).toEqual([]);
      expect(congestion.minorStretches.map(m => m.id)).toEqual(['placed']);
    });

    it('always answers sorted stretches that overlap nothing, whatever it is given', () => {
      // A small repeatable generator: no test depends on the machine's dice.
      let seed = 20261205;
      const random = () => {
        seed = (seed * 1664525 + 1013904223) % 4294967296;
        return seed / 4294967296;
      };
      const pick = <T>(choices: T[]): T =>
        choices[Math.floor(random() * choices.length)];
      for (let round = 0; round < 300; round++) {
        const traffic = Array.from(
          { length: Math.floor(random() * 10) },
          () => {
            const start = Math.floor(random() * 100);
            return jam(start, start + 1 + Math.floor(random() * 8), {
              simpleCategory: pick([
                'JAM',
                'ROAD_WORK',
                'OTHER',
                'ROAD_CLOSURE',
              ]),
              magnitudeOfDelay: pick([0, 1, 1, 2, 3, undefined]),
              delaySeconds: pick([undefined, 10, 20, 45, 90, 130, 300, 700]),
              eventId: random() < 0.3 ? pick(['E1', 'E2']) : undefined,
            });
          },
        );
        const congestion = answerFor(traffic);
        const { zones, minorStretches } = congestion;
        const all = [...zones, ...minorStretches].sort(
          (a, b) => a.startMeters - b.startMeters,
        );
        expect(new Set(all.map(s => s.id)).size).toBe(all.length);
        all.forEach((s, i) => {
          expect(s.endMeters - s.startMeters).toBeGreaterThanOrEqual(1);
          if (i > 0) {
            expect(s.startMeters).toBeGreaterThanOrEqual(all[i - 1].endMeters);
          }
        });
        minorStretches.forEach((m, i) => {
          expect(Object.keys(m).sort()).toEqual([
            'delaySeconds',
            'direction',
            'endMeters',
            'id',
            'kind',
            'roadName',
            'startMeters',
          ]);
          expect(m.kind).not.toBe('closure');
          if (i > 0) {
            expect(m.startMeters).toBeGreaterThan(
              minorStretches[i - 1].startMeters,
            );
          }
        });
      }
    });
  });

  describe('indexes it cannot take on trust', () => {
    const answerFor = (
      startPointIndex: number,
      endPointIndex: number,
      rest: object = {},
    ) =>
      read({
        traffic: [jam(startPointIndex, endPointIndex, rest)],
        roads: [],
      });
    const zonesFor = (startPointIndex: number, endPointIndex: number) =>
      answerFor(startPointIndex, endPointIndex)!.zones;

    it('pulls indexes off either end back onto the path', () => {
      const [early] = zonesFor(-5, 10);
      expect(early.startMeters).toBe(0);
      expect(early.endMeters).toBeCloseTo(1000, 6);
      const [late] = zonesFor(90, 5000);
      expect(late.startMeters).toBeCloseTo(9000, 6);
      expect(late.endMeters).toBeCloseTo(10_000, 6);
      const [whole] = zonesFor(-1, 101);
      expect(whole.startMeters).toBe(0);
      expect(whole.endMeters).toBeCloseTo(10_000, 6);
    });

    // A stretch the service graded moderate or heavy that cannot be put on
    // the path is traffic somewhere unknown. Leaving it out would send the
    // route as confirmed clear, so nothing is known instead.
    it('is unknown when a graded stretch lies wholly off the path', () => {
      expect(answerFor(500, 600)).toBeNull();
      expect(answerFor(-20, -10)).toBeNull();
      expect(
        answerFor(150, 180, {
          simpleCategory: 'ROAD_CLOSURE',
          magnitudeOfDelay: 4,
        }),
      ).toBeNull();
    });

    it('is unknown when a graded stretch runs backwards', () => {
      expect(answerFor(35, 20)).toBeNull();
      expect(
        answerFor(50, 20, { magnitudeOfDelay: 3, delaySeconds: 900 }),
      ).toBeNull();
    });

    it('is unknown when a graded stretch has no length', () => {
      expect(answerFor(20, 20)).toBeNull();
      expect(
        answerFor(40, 40, {
          simpleCategory: 'ROAD_CLOSURE',
          magnitudeOfDelay: 4,
        }),
      ).toBeNull();
      // Two points of the path at the same place.
      const doubled = [...path.slice(0, 21), path[20], ...path.slice(21)];
      expect(read({ traffic: [jam(20, 21)], roads: [] }, doubled)).toBeNull();
    });

    it('is unknown when the indexes of a graded stretch are not whole numbers', () => {
      expect(answerFor(20.5, 35)).toBeNull();
      expect(answerFor(20, 35.25)).toBeNull();
      expect(answerFor(10.5, 20.5, { magnitudeOfDelay: 3 })).toBeNull();
      expect(answerFor(NaN, 35)).toBeNull();
      expect(answerFor(20, Infinity)).toBeNull();
      expect(
        answerFor('20' as unknown as number, '35' as unknown as number),
      ).toBeNull();
    });

    it('is unknown for one graded stretch it cannot place, whatever else it can', () => {
      expect(
        read({ traffic: [jam(40, 50), jam(35, 20)], roads: [] }),
      ).toBeNull();
      expect(
        read({
          traffic: [jam(1.5, 3, { magnitudeOfDelay: 1, delaySeconds: 600 })],
          roads: [],
        }),
      ).toBeNull();
    });

    it('leaves out a stretch too light to be a zone that it cannot place', () => {
      const light = { magnitudeOfDelay: 1, delaySeconds: 60 };
      for (const [start, end] of [
        [35, 20],
        [500, 600],
        [20, 20],
        [20.5, 35],
        [NaN, 35],
      ]) {
        expect(answerFor(start, end, light)!.zones).toEqual([]);
      }
      const congestion = read({
        traffic: [jam(35, 20, light), jam(40, 50)],
        roads: [],
      })!;
      expect(congestion.zones.map(z => z.id)).toEqual(['jam-4000-5000']);
    });

    it('keeps the good roads beside a bad one', () => {
      const congestion = read({
        traffic: [jam(40, 50)],
        roads: [
          {
            startPointIndex: 9,
            endPointIndex: 3,
            importance: 0,
            roadNumbers: ['I-5'],
          },
          {
            startPointIndex: 30,
            endPointIndex: 900,
            importance: 1,
            roadNumbers: ['I-80'],
          },
        ],
      })!;
      expect(congestion.zones.map(z => z.id)).toEqual(['jam-4000-5000']);
      expect(congestion.zones[0].roadName).toBe('I-80 East');
      expect(congestion.roads).toEqual([
        {
          startMeters: expect.closeTo(3000, 6),
          endMeters: expect.closeTo(10_000, 6),
          name: 'I-80 East',
        },
      ]);
    });
  });

  describe('the road a zone is on', () => {
    const roads = [
      {
        startPointIndex: 0,
        endPointIndex: 30,
        importance: 1,
        roadNumbers: [],
        streetName: 'J Street',
      },
      {
        startPointIndex: 30,
        endPointIndex: 60,
        importance: 0,
        roadNumbers: ['US-50'],
      },
    ];
    const nameOf = (startPointIndex: number, endPointIndex: number) =>
      read({ traffic: [jam(startPointIndex, endPointIndex)], roads })!.zones[0]
        .roadName;

    it('is the road the route follows where the zone starts', () => {
      expect(nameOf(10, 20)).toBe('J Street');
      // Mostly on US-50, but a driver meets it on J Street.
      expect(nameOf(25, 55)).toBe('J Street');
      // A zone starting where one road hands over to the next is on the next.
      expect(nameOf(30, 40)).toBe('US-50 East');
    });

    it('is otherwise the road it shares the most ground with', () => {
      const gap = [
        {
          startPointIndex: 10,
          endPointIndex: 20,
          importance: 1,
          roadNumbers: [],
          streetName: 'J Street',
        },
        {
          startPointIndex: 20,
          endPointIndex: 60,
          importance: 0,
          roadNumbers: ['US-50'],
        },
      ];
      const [zone1] = read({ traffic: [jam(5, 40)], roads: gap })!.zones;
      expect(zone1.roadName).toBe('US-50 East');
    });

    it('is unknown where no named road reaches', () => {
      expect(nameOf(70, 90)).toBeNull();
      expect(
        read({ traffic: [jam(70, 90)], roads: [] })!.zones[0].roadName,
      ).toBeNull();
    });
  });

  it('reads the direction from the way the path runs through the zone', () => {
    // East for 2 km, then north for 2 km.
    const bend = [
      ...Array.from({ length: 21 }, (_, i) => at(i * 100)),
      ...Array.from({ length: 20 }, (_, i) => at(2000, (i + 1) * 100)),
    ];
    const roads = [
      {
        startPointIndex: 0,
        endPointIndex: 40,
        importance: 0,
        roadNumbers: ['CA-99'],
      },
    ];
    const congestion = read(
      { traffic: [jam(2, 10), jam(25, 38, { magnitudeOfDelay: 3 })], roads },
      bend,
    )!;
    expect(congestion.zones.map(z => [z.direction, z.roadName])).toEqual([
      ['east', 'CA-99 East'],
      ['north', 'CA-99 North'],
    ]);
  });

  describe('a zone that runs on from its road onto the next', () => {
    // East for `eastSteps` steps, then north for 30, `step` meters each.
    const corner = (eastSteps: number, step: number) => [
      ...Array.from({ length: eastSteps + 1 }, (_, i) => at(i * step)),
      ...Array.from({ length: 30 }, (_, i) =>
        at(eastSteps * step, (i + 1) * step),
      ),
    ];
    const us50 = (endPointIndex: number) => ({
      startPointIndex: 0,
      endPointIndex,
      importance: 0,
      roadNumbers: ['US-50'],
    });
    const i5 = (startPointIndex: number) => ({
      startPointIndex,
      endPointIndex: startPointIndex + 30,
      importance: 0,
      roadNumbers: ['I-5'],
    });

    it('takes its direction from the ground it covers on its own road', () => {
      // 300 m on US-50 heading east, then 1.5 km on I-5 heading north.
      const congestion = read(
        { traffic: [jam(27, 45)], roads: [us50(30), i5(30)] },
        corner(30, 100),
      )!;
      expect(congestion.roads.map(r => r.name)).toEqual([
        'US-50 East',
        'I-5 North',
      ]);
      const [zone1] = congestion.zones;
      // Never "US-50 North": the route does not drive US-50 north.
      expect(zone1.roadName).toBe('US-50 East');
      expect(zone1.direction).toBe('east');
      expect(zone1.endMeters - zone1.startMeters).toBeCloseTo(1800, 6);
    });

    it('gives a bare road number when too little of it is on that road to tell', () => {
      // 20 m on US-50, then 280 m north on I-5.
      const [zone1] = read(
        { traffic: [jam(29, 44)], roads: [us50(30), i5(30)] },
        corner(30, 20),
      )!.zones;
      expect(zone1.roadName).toBe('US-50');
      expect(zone1.direction).toBeNull();
    });

    it('does the same on the road it shares the most ground with', () => {
      // No named road where the zone starts: it is named after I-5.
      const [zone1] = read(
        { traffic: [jam(10, 33)], roads: [i5(30)] },
        corner(30, 100),
      )!.zones;
      expect(zone1.roadName).toBe('I-5 North');
      expect(zone1.direction).toBe('north');
    });

    it('reads a zone on no named road from its first point to its last', () => {
      const [zone1] = read(
        { traffic: [jam(10, 33)], roads: [] },
        corner(30, 100),
      )!.zones;
      expect(zone1.roadName).toBeNull();
      expect(zone1.direction).toBe('east');
    });
  });

  it('has no direction for a zone too short to tell, and then a bare road number', () => {
    const fine = eastward(101, 20);
    const [short] = read(
      {
        traffic: [jam(10, 11)],
        roads: [
          {
            startPointIndex: 0,
            endPointIndex: 100,
            importance: 0,
            roadNumbers: ['US-50'],
          },
        ],
      },
      fine,
    )!.zones;
    expect(short.direction).toBeNull();
    expect(short.roadName).toBe('US-50');
    expect(short.endMeters - short.startMeters).toBeCloseTo(20, 6);
  });

  it("uses the direction in the road's own label when it has one", () => {
    const [zone1] = read({
      traffic: [jam(20, 35)],
      roads: [
        {
          startPointIndex: 0,
          endPointIndex: 100,
          importance: 0,
          roadNumbers: ['I-80 W'],
        },
      ],
    })!.zones;
    expect(zone1.roadName).toBe('I-80 West');
    // The direction itself is still the way the path runs.
    expect(zone1.direction).toBe('east');
  });

  it('merges and settles overlaps between the stretches it was given', () => {
    const congestion = read({
      traffic: [
        jam(0, 30, { delaySeconds: 300, eventId: 'A' }),
        jam(31, 50, { delaySeconds: 60, eventId: 'B' }),
        jam(10, 20, { magnitudeOfDelay: 3, eventId: 'C' }),
      ],
      roads: [],
    })!;
    expect(
      congestion.zones.map(z => [
        z.id,
        Math.round(z.startMeters),
        Math.round(z.endMeters),
        z.severity,
        z.delaySeconds,
      ]),
    ).toEqual([
      ['A', 0, 1000, 'moderate', 100],
      ['C', 1000, 2000, 'heavy', null],
      // The rest of A (100 s of its 300) and B, 100 m on, as one.
      ['A~2', 2000, 5000, 'moderate', 160],
    ]);
  });

  describe('the roads the route follows', () => {
    it('gives the ground to the more important road where two overlap', () => {
      const congestion = read({
        traffic: [],
        roads: [
          {
            startPointIndex: 0,
            endPointIndex: 60,
            importance: 1,
            roadNumbers: [],
            streetName: 'J Street',
          },
          {
            startPointIndex: 40,
            endPointIndex: 100,
            importance: 0,
            roadNumbers: ['I-80'],
          },
        ],
      })!;
      expect(congestion.roads).toEqual([
        {
          startMeters: 0,
          endMeters: expect.closeTo(4000, 6),
          name: 'J Street',
        },
        {
          startMeters: expect.closeTo(4000, 6),
          endMeters: expect.closeTo(10_000, 6),
          name: 'I-80 East',
        },
      ]);
    });

    it('splits a lesser road around a more important one inside it', () => {
      const congestion = read({
        traffic: [],
        roads: [
          {
            startPointIndex: 0,
            endPointIndex: 100,
            importance: 5,
            roadNumbers: ['US-50'],
          },
          {
            startPointIndex: 40,
            endPointIndex: 60,
            importance: 2,
            roadNumbers: ['SR-51'],
          },
        ],
      })!;
      expect(
        congestion.roads.map(r => [
          Math.round(r.startMeters),
          Math.round(r.endMeters),
          r.name,
        ]),
      ).toEqual([
        [0, 4000, 'US-50 East'],
        [4000, 6000, 'SR-51 East'],
        [6000, 10_000, 'US-50 East'],
      ]);
    });

    it('lets the earlier of two equally important roads keep the ground', () => {
      const congestion = read({
        traffic: [],
        roads: [
          {
            startPointIndex: 50,
            endPointIndex: 100,
            importance: Infinity,
            roadNumbers: ['I-5'],
          },
          {
            startPointIndex: 0,
            endPointIndex: 60,
            importance: Infinity,
            roadNumbers: ['I-80'],
          },
        ],
      })!;
      expect(
        congestion.roads.map(r => [
          Math.round(r.startMeters),
          Math.round(r.endMeters),
          r.name,
        ]),
      ).toEqual([
        [0, 6000, 'I-80 East'],
        [6000, 10_000, 'I-5 East'],
      ]);
    });

    it('leaves out a stretch with no name, or with no length', () => {
      const congestion = read({
        traffic: [],
        roads: [
          {
            startPointIndex: 0,
            endPointIndex: 50,
            importance: 0,
            roadNumbers: [],
          },
          {
            startPointIndex: 60,
            endPointIndex: 60,
            importance: 0,
            roadNumbers: ['I-80'],
          },
          {
            startPointIndex: 70,
            endPointIndex: 80,
            importance: 3,
            roadNumbers: [],
            streetName: 'L Street',
          },
        ],
      })!;
      expect(congestion.roads.map(r => r.name)).toEqual(['L Street']);
    });
  });
});

describe('remeasureCongestion', () => {
  /** The indexes server.ts keeps when it thins a path, written out again. */
  const everyNth = (length: number, count: number) =>
    Array.from({ length: count }, (_, i) =>
      Math.round((i * (length - 1)) / (count - 1)),
    );
  const all = (length: number) => Array.from({ length }, (_, i) => i);
  /** A minor stretch with only what a test cares about filled in. */
  const minorStretch = (
    startMeters: number,
    endMeters: number,
    rest: Partial<MinorStretch> = {},
  ): MinorStretch => ({
    id: `m${startMeters}`,
    startMeters,
    endMeters,
    delaySeconds: null,
    roadName: null,
    direction: null,
    kind: 'jam',
    ...rest,
  });

  const congestionOn = (
    points: LatLng[],
    zones: CongestionZone[],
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

  it('moves nothing when every point is kept', () => {
    const points = eastward(101);
    const offsets = pathOffsets(points);
    const given = congestionOn(
      points,
      [
        zone(offsets[20], offsets[35], { id: 'a', delaySeconds: 360 }),
        zone(offsets[90], offsets[100], { id: 'b', severity: 'heavy' }),
      ],
      [{ startMeters: 0, endMeters: offsets[100], name: 'US-50 East' }],
      [minorStretch(offsets[50], offsets[60], { id: 'm', delaySeconds: 45 })],
    );
    expect(remeasureCongestion(given, points, all(101))).toEqual(given);
  });

  // 50 km heading east in 20 m steps, stepping half a meter to one side and
  // back with every point: the full path is longer than the straight line a
  // thinned copy all but follows.
  const zigzag = Array.from({ length: 2501 }, (_, i) =>
    at(i * 20, i % 2 === 0 ? 0.5 : -0.5),
  );
  const full = pathOffsets(zigzag);
  const kept = everyNth(zigzag.length, 400);
  const keptPoints = kept.map(i => zigzag[i]);

  it('measures the length along the thinned points', () => {
    const out = remeasureCongestion(congestionOn(zigzag, []), zigzag, kept)!;
    const thinnedLength = pathOffsets(keptPoints)[399];
    expect(out.lengthMeters).toBeCloseTo(thinnedLength, 6);
    // The thinned path cut the corners: it is some 60 m shorter.
    expect(full[2500] - out.lengthMeters).toBeGreaterThan(50);
    expect(out.zones).toEqual([]);
    expect(out.roads).toEqual([]);
  });

  it('lands a zone where it is on the ground, not where the full path measured it', () => {
    // Points 1000 and 1500 are 20 km and 30 km east of the start.
    const given = congestionOn(
      zigzag,
      [zone(full[1000], full[1500], { id: 'a', delaySeconds: 360 })],
      [{ startMeters: full[500], endMeters: full[2500], name: 'I-80 East' }],
    );
    const out = remeasureCongestion(given, zigzag, kept)!;
    const [moved] = out.zones;

    // The full path counts every step sideways: 25 m too far by here.
    expect(full[1000] - 20_000).toBeGreaterThan(20);
    expect(Math.abs(moved.startMeters - 20_000)).toBeLessThan(1.5);
    expect(Math.abs(moved.endMeters - 30_000)).toBeLessThan(1.5);

    // Between the kept points on either side, the same share of the way.
    const thinned = pathOffsets(keptPoints);
    const after = kept.findIndex(i => i >= 1000);
    expect(kept[after]).toBeGreaterThan(1000);
    const share =
      (full[1000] - full[kept[after - 1]]) /
      (full[kept[after]] - full[kept[after - 1]]);
    expect(moved.startMeters).toBeCloseTo(
      thinned[after - 1] + share * (thinned[after] - thinned[after - 1]),
      6,
    );

    // Nothing else about the zone changes.
    expect({ ...moved, startMeters: 0, endMeters: 0 }).toEqual(
      zone(0, 0, { id: 'a', delaySeconds: 360 }),
    );
    expect(out.checkedAt).toBe(given.checkedAt);
    expect(out.source).toBe('tomtom');

    // A stretch that ran to the end of the path still ends at its end.
    expect(out.roads).toHaveLength(1);
    expect(Math.abs(out.roads[0].startMeters - 10_000)).toBeLessThan(1.5);
    expect(out.roads[0].endMeters).toBe(out.lengthMeters);
    expect(out.roads[0].name).toBe('I-80 East');
  });

  it('lands a zone that starts on a kept point exactly on it', () => {
    const index = kept[137];
    const given = congestionOn(zigzag, [zone(full[index], full[index] + 500)]);
    const out = remeasureCongestion(given, zigzag, kept)!;
    expect(out.zones[0].startMeters).toBeCloseTo(
      pathOffsets(keptPoints)[137],
      9,
    );
  });

  it('keeps zones in order, apart, and inside the path', () => {
    const zones = [
      zone(0, full[10]),
      zone(full[10], full[900], { severity: 'heavy' }),
      zone(full[1203], full[1207]),
      zone(full[2400], full[2500], { severity: 'heavy' }),
    ];
    const out = remeasureCongestion(congestionOn(zigzag, zones), zigzag, kept)!;
    expect(out.zones).toHaveLength(4);
    expect(out.zones[0].startMeters).toBe(0);
    expect(out.zones[3].endMeters).toBe(out.lengthMeters);
    out.zones.forEach((z, i) => {
      expect(z.startMeters).toBeLessThan(z.endMeters);
      expect(z.endMeters).toBeLessThanOrEqual(out.lengthMeters);
      if (i > 0) {
        expect(z.startMeters).toBeGreaterThanOrEqual(
          out.zones[i - 1].endMeters,
        );
      }
    });
  });

  it('lands a minor stretch where it is on the ground, as it does a zone', () => {
    const given = congestionOn(
      zigzag,
      [zone(full[1000], full[1500], { id: 'a' })],
      [],
      [minorStretch(full[1600], full[1700], { id: 'm', delaySeconds: 90 })],
    );
    const out = remeasureCongestion(given, zigzag, kept)!;
    const [moved] = out.minorStretches;
    expect(Math.abs(moved.startMeters - 32_000)).toBeLessThan(1.5);
    expect(Math.abs(moved.endMeters - 34_000)).toBeLessThan(1.5);
    expect({ ...moved, startMeters: 0, endMeters: 0 }).toEqual(
      minorStretch(0, 0, { id: 'm', delaySeconds: 90 }),
    );
  });

  it('pulls offsets off either end back onto the path', () => {
    const given = congestionOn(zigzag, [zone(-50, full[2500] + 900)]);
    const out = remeasureCongestion(given, zigzag, kept)!;
    expect(out.zones[0].startMeters).toBe(0);
    expect(out.zones[0].endMeters).toBe(out.lengthMeters);
  });

  describe('what thinning leaves with no length', () => {
    // Out 500 m and straight back, then on: thinning skips the detour.
    const detour = [START, at(0, 500), START, at(1000)];
    const offsets = pathOffsets(detour);

    it('drops a stretch of road', () => {
      const given = congestionOn(
        detour,
        [zone(offsets[2], offsets[3], { id: 'kept' })],
        [
          {
            startMeters: offsets[1],
            endMeters: offsets[2],
            name: 'Detour Road',
          },
        ],
      );
      const out = remeasureCongestion(given, detour, [0, 2, 3])!;
      expect(out.lengthMeters).toBeCloseTo(1000, 6);
      expect(out.zones.map(z => z.id)).toEqual(['kept']);
      expect(out.zones[0].startMeters).toBe(0);
      expect(out.zones[0].endMeters).toBe(out.lengthMeters);
      expect(out.roads).toEqual([]);
    });

    it('drops a minor stretch, and still knows the rest', () => {
      const given = congestionOn(
        detour,
        [zone(offsets[2], offsets[3], { id: 'kept' })],
        [],
        [minorStretch(0, offsets[1], { id: 'gone', delaySeconds: 90 })],
      );
      const out = remeasureCongestion(given, detour, [0, 2, 3])!;
      expect(out).not.toBeNull();
      expect(out.zones.map(z => z.id)).toEqual(['kept']);
      expect(out.minorStretches).toEqual([]);
      // With the detour kept, so is the stretch on it.
      expect(
        remeasureCongestion(given, detour, [0, 1, 2, 3])!.minorStretches.map(
          m => m.id,
        ),
      ).toEqual(['gone']);
    });

    it('is unknown for a zone, which would otherwise be sent as clear', () => {
      const given = congestionOn(detour, [
        zone(0, offsets[1], { id: 'gone' }),
        zone(offsets[2], offsets[3], { id: 'kept' }),
      ]);
      expect(remeasureCongestion(given, detour, [0, 2, 3])).toBeNull();
      // With the detour kept, so is its zone.
      expect(
        remeasureCongestion(given, detour, [0, 1, 2, 3])!.zones.map(z => z.id),
      ).toEqual(['gone', 'kept']);
    });
  });

  it('copies only the fields of the contract', () => {
    const points = eastward(11);
    const given = congestionOn(
      points,
      [{ ...zone(100, 400), eventDetail: 'internal' } as CongestionZone],
      [
        {
          startMeters: 0,
          endMeters: 1000,
          name: 'J Street',
          lanes: 4,
        } as never,
      ],
      [
        {
          ...minorStretch(500, 600),
          severity: 'moderate',
          magnitudeOfDelay: 1,
        } as MinorStretch,
      ],
    );
    const out = remeasureCongestion(
      { ...given, debug: true } as RouteCongestion,
      points,
      all(11),
    )!;
    expect(Object.keys(out).sort()).toEqual([
      'checkedAt',
      'lengthMeters',
      'minorStretches',
      'roads',
      'source',
      'zones',
    ]);
    expect(Object.keys(out.zones[0]).sort()).toEqual([
      'delaySeconds',
      'direction',
      'endMeters',
      'id',
      'kind',
      'roadName',
      'severity',
      'startMeters',
    ]);
    expect(Object.keys(out.roads[0]).sort()).toEqual([
      'endMeters',
      'name',
      'startMeters',
    ]);
    // Never a severity on a minor stretch, whatever it came with.
    expect(Object.keys(out.minorStretches[0]).sort()).toEqual([
      'delaySeconds',
      'direction',
      'endMeters',
      'id',
      'kind',
      'roadName',
      'startMeters',
    ]);
  });

  it('is unknown when the thinned path has nothing to measure along', () => {
    const points = eastward(5);
    const given = congestionOn(points, []);
    expect(remeasureCongestion(given, points, [0])).toBeNull();
    expect(remeasureCongestion(given, [START], [0])).toBeNull();
    expect(remeasureCongestion(given, [START, START], [0, 1])).toBeNull();
    expect(remeasureCongestion(given, points, [0, 99])).toBeNull();
  });
});

describe('attributeDelay', () => {
  /** The trip the radar's numbers come from: 2004 s live, 1446 s free. */
  const reading = (
    liveSeconds = 2004,
    freeSeconds = 1446,
    checkedAt = NOW.toISOString(),
  ): TrafficReading => ({
    level: trafficLevel(liveSeconds / 60, freeSeconds / 60),
    liveMinutes: liveSeconds / 60,
    freeFlowMinutes: freeSeconds / 60,
    checkedAt,
    source: 'tomtom',
  });
  /** Congestion with a zone and a minor stretch carrying the delays given. */
  const congestionWith = (
    zoneDelay: number | null,
    minorDelay: number | null,
  ): RouteCongestion => ({
    checkedAt: NOW.toISOString(),
    source: 'tomtom',
    lengthMeters: 10_000,
    zones: [zone(1000, 2000, { id: 'z', delaySeconds: zoneDelay })],
    roads: [],
    minorStretches: [
      {
        id: 'm',
        startMeters: 3000,
        endMeters: 4000,
        delaySeconds: minorDelay,
        roadName: null,
        direction: null,
        kind: 'jam',
      },
    ],
  });
  const leftover = (answer: ReturnType<typeof attributeDelay>) => [
    answer.unmarkedDelaySeconds,
    answer.unmarkedLevel,
  ];

  it('is what the zones and minor stretches leave of the trip delay, with its level', () => {
    expect(reading().level).toBe('moderate');
    // 558 s in all; 269 placed leaves 289, under a fifth of 1446 s.
    expect(
      leftover(attributeDelay(congestionWith(200, 69), reading())),
    ).toEqual([289, 'light']);
    // One second less placed leaves 290: a fifth or more, and four minutes.
    expect(
      leftover(attributeDelay(congestionWith(200, 68), reading())),
    ).toEqual([290, 'moderate']);
  });

  it('is nothing, and light, when more was placed than the trip delay', () => {
    expect(
      leftover(attributeDelay(congestionWith(500, 100), reading())),
    ).toEqual([0, 'light']);
    // A trip faster than with no traffic has no delay to place.
    expect(
      leftover(attributeDelay(congestionWith(null, null), reading(1400))),
    ).toEqual([0, 'light']);
  });

  it('counts a stretch without a delay as none', () => {
    expect(
      leftover(attributeDelay(congestionWith(null, 69), reading())),
    ).toEqual([489, 'moderate']);
    expect(
      leftover(attributeDelay(congestionWith(200, null), reading())),
    ).toEqual([358, 'moderate']);
    expect(
      leftover(attributeDelay(congestionWith(null, null), reading())),
    ).toEqual([558, 'moderate']);
  });

  it('is in whole seconds, whatever the delays placed were', () => {
    expect(
      leftover(attributeDelay(congestionWith(100.4, 0.3), reading())),
    ).toEqual([457, 'moderate']);
  });

  it('is unknown with no traffic level, or one read at another time', () => {
    expect(leftover(attributeDelay(congestionWith(200, 69), null))).toEqual([
      null,
      null,
    ]);
    const later = reading(2004, 1446, '2026-12-04T15:05:00.000Z');
    expect(leftover(attributeDelay(congestionWith(200, 69), later))).toEqual([
      null,
      null,
    ]);
  });

  it('changes nothing else about the congestion', () => {
    const given = congestionWith(200, 69);
    const copy = JSON.parse(JSON.stringify(given));
    const { unmarkedDelaySeconds, unmarkedLevel, ...rest } = attributeDelay(
      given,
      reading(),
    );
    expect(unmarkedDelaySeconds).toBe(289);
    expect(unmarkedLevel).toBe('light');
    expect(rest).toEqual(copy);
    expect(given).toEqual(copy);
  });

  it('never grades what is left worse than the whole trip', () => {
    const rank: Record<TrafficLevel, number> = {
      light: 0,
      moderate: 1,
      heavy: 2,
    };
    for (let free = 60; free <= 7200; free += 237) {
      for (let delay = 0; delay <= 3600; delay += 59) {
        const traffic = reading(free + delay, free);
        for (const placed of [0, 1, 30, 239, 240, 600, delay, delay + 5]) {
          const answer = attributeDelay(congestionWith(placed, null), traffic);
          expect(answer.unmarkedDelaySeconds).toBe(Math.max(0, delay - placed));
          expect(rank[answer.unmarkedLevel!]).toBeLessThanOrEqual(
            rank[traffic.level],
          );
        }
      }
    }
  });
});
