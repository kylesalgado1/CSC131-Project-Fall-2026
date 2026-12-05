import { toIso } from '../../prediction/calendar';
import { TomTomRoute } from '../../prediction/providers/routing/tomtom';
import {
  formatClock,
  nextWednesday,
  parseCoordinate,
  parseTimes,
  sectionsSummary,
} from '../checkTrip';

describe('parseCoordinate', () => {
  it('reads latitude and longitude', () => {
    expect(parseCoordinate('38.5593, -121.4237', '--to')).toEqual({
      lat: 38.5593,
      lng: -121.4237,
    });
  });

  it.each([
    '',
    'abc',
    '12.34',
    '12.34,56.78,9',
    '91,0',
    '0,181',
    '12.34,',
    ',56.78',
    ' , ',
  ])('rejects %p without repeating it', text => {
    let message = '';
    try {
      parseCoordinate(text, '--from');
    } catch (error) {
      message = (error as Error).message;
    }
    expect(message).toContain('--from must look like');
    if (text) {
      expect(message).not.toContain(text);
    }
  });
});

describe('parseTimes', () => {
  it('reads times into minutes after midnight', () => {
    expect(parseTimes('07:00,18:30, 6:05')).toEqual([420, 1110, 365]);
  });

  it.each(['7', '24:00', '12:60', 'noon', ''])('rejects %p', text => {
    expect(() => parseTimes(text)).toThrow('--times must look like');
  });

  it('formats minutes back into a clock', () => {
    expect(formatClock(420)).toBe('07:00');
    expect(formatClock(1110)).toBe('18:30');
  });
});

describe('nextWednesday', () => {
  // 2026-10-21 is a Wednesday.
  it('is the following week when today is Wednesday', () => {
    expect(toIso(nextWednesday(new Date('2026-10-21T19:00:00Z')))).toBe(
      '2026-10-28',
    );
  });

  it.each([
    ['2026-10-19T19:00:00Z', '2026-10-21'], // Monday
    ['2026-10-22T19:00:00Z', '2026-10-28'], // Thursday
    ['2026-10-25T19:00:00Z', '2026-10-28'], // Sunday
  ])('from %s is %s', (now, expected) => {
    expect(toIso(nextWednesday(new Date(now)))).toBe(expected);
  });

  it('uses the local date, not the UTC date', () => {
    // 02:00 UTC on Thursday 10/22 is still Wednesday evening in California.
    expect(toIso(nextWednesday(new Date('2026-10-22T02:00:00Z')))).toBe(
      '2026-10-28',
    );
  });
});

describe('sectionsSummary', () => {
  const NOW = new Date('2026-12-04T15:00:00Z');
  // Eleven points about a kilometre apart, heading east, at coordinates no
  // summary line should ever repeat.
  const points = Array.from({ length: 11 }, (_, i) => ({
    lat: 38.5612345,
    lng: -121.4234567 + i * 0.0114567,
  }));
  /** The trip the radar's numbers come from: 2004 s live, 1446 s free. */
  const route = (rest: Partial<TomTomRoute> = {}): TomTomRoute => ({
    points,
    distanceMiles: 6.2,
    noTrafficMinutes: 1446 / 60,
    noTrafficReported: true,
    travelMinutes: 2004 / 60,
    trafficDelaySeconds: 540,
    sections: {
      traffic: [
        {
          startPointIndex: 0,
          endPointIndex: 2,
          simpleCategory: 'JAM',
          magnitudeOfDelay: 3,
          delaySeconds: 200,
          eventId: 'TTL-1',
        },
        {
          startPointIndex: 4,
          endPointIndex: 5,
          simpleCategory: 'JAM',
          magnitudeOfDelay: 1,
          delaySeconds: 69,
        },
        // Too little delay to be a minor stretch.
        {
          startPointIndex: 6,
          endPointIndex: 7,
          magnitudeOfDelay: 0,
          delaySeconds: 20,
        },
        { startPointIndex: 8, endPointIndex: 9 },
      ],
      roads: [
        {
          startPointIndex: 0,
          endPointIndex: 10,
          importance: 0,
          roadNumbers: [],
          streetName: 'Elm Street',
        },
      ],
    },
    ...rest,
  });

  it('counts the sections and sets the delay placed against the trip delay', () => {
    expect(sectionsSummary(route(), NOW)).toEqual([
      'Traffic sections: 4 (by magnitude 0-4: 1, 1, 0, 1, 0; none given: 1), 3 with a delay',
      'Delay on the sections, added up, every report: 289 s',
      'Same, with a repeated report of one event counted once: 289 s',
      'Live time less no-traffic time: 558 s',
      "TomTom's trafficDelayInSeconds: 540 s",
      'Delay placed on zones and minor stretches: 269 s',
      'Delay tied to no stretch: 289 s (level light, whole trip moderate)',
      'Zones: 1, minor stretches: 1',
    ]);
  });

  it('adds up a repeated report of one event once beside every report, as the placed delay counts it', () => {
    const base = route();
    const sections = base.sections!;
    // TomTom repeats a 120 s event over the same points; the same event id
    // over other points is a different stretch and still counts.
    const repeated = {
      startPointIndex: 4,
      endPointIndex: 5,
      simpleCategory: 'JAM',
      magnitudeOfDelay: 1,
      delaySeconds: 120,
      eventId: 'TTL-2',
    };
    const lines = sectionsSummary(
      route({
        sections: {
          ...sections,
          traffic: [
            repeated,
            { ...repeated },
            { ...repeated, startPointIndex: 7, endPointIndex: 8 },
          ],
        },
      }),
      NOW,
    );
    expect(lines.slice(0, 3)).toEqual([
      'Traffic sections: 3 (by magnitude 0-4: 0, 3, 0, 0, 0; none given: 0), 3 with a delay',
      'Delay on the sections, added up, every report: 360 s',
      'Same, with a repeated report of one event counted once: 240 s',
    ]);
    expect(lines).toContain('Delay placed on zones and minor stretches: 240 s');
  });

  it('never prints a coordinate, an offset or a road name', () => {
    const text = sectionsSummary(route(), NOW).join('\n');
    expect(text).not.toMatch(/\d\.\d/);
    expect(text).not.toContain('38');
    expect(text).not.toContain('121');
    expect(text).not.toContain('Elm');
    expect(text).not.toContain('TTL');
  });

  it('says what TomTom left out', () => {
    expect(
      sectionsSummary(
        route({ noTrafficReported: false, trafficDelaySeconds: undefined }),
        NOW,
      ),
    ).toEqual([
      'Traffic sections: 4 (by magnitude 0-4: 1, 1, 0, 1, 0; none given: 1), 3 with a delay',
      'Delay on the sections, added up, every report: 289 s',
      'Same, with a repeated report of one event counted once: 289 s',
      'Live time less no-traffic time: not reported',
      "TomTom's trafficDelayInSeconds: not reported",
      'Delay placed on zones and minor stretches: 269 s',
      'Delay tied to no stretch: not known (level not known, whole trip not known)',
      'Zones: 1, minor stretches: 1',
    ]);
    expect(sectionsSummary(route({ sections: undefined }), NOW)).toEqual([
      'TomTom said nothing about the stretches of this route.',
    ]);
  });

  it('says when the congestion is unknown', () => {
    const lines = sectionsSummary(
      route({
        sections: {
          traffic: [
            { startPointIndex: 6, endPointIndex: 2, magnitudeOfDelay: 3 },
          ],
          roads: [],
        },
      }),
      NOW,
    );
    expect(lines[lines.length - 1]).toBe(
      'Congestion: unknown (a graded stretch could not be placed on the path)',
    );
  });
});
