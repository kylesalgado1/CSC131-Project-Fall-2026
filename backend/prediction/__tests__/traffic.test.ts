import {
  HEAVY_DELAY_MINUTES,
  HEAVY_RATIO,
  MODERATE_DELAY_MINUTES,
  MODERATE_RATIO,
  trafficLevel,
  trafficReading,
} from '../traffic';

const CHECKED_AT = new Date('2026-10-21T15:00:00Z');

describe('traffic thresholds', () => {
  it('are the agreed figures', () => {
    expect(HEAVY_RATIO).toBe(1.5);
    expect(HEAVY_DELAY_MINUTES).toBe(10);
    expect(MODERATE_RATIO).toBe(1.2);
    expect(MODERATE_DELAY_MINUTES).toBe(4);
  });
});

describe('trafficLevel', () => {
  it('is light with no delay, or when faster than free-flow', () => {
    expect(trafficLevel(20, 20)).toBe('light');
    expect(trafficLevel(18, 20)).toBe('light');
  });

  it('is moderate at exactly 1.2 times and 4 minutes slower', () => {
    // 24 / 20 = 1.2, 24 - 20 = 4.
    expect(trafficLevel(24, 20)).toBe('moderate');
  });

  it('is light just below the moderate ratio', () => {
    // 23.9 / 20 < 1.2, though the delay is 3.9.
    expect(trafficLevel(23.9, 20)).toBe('light');
    // 47.9 / 40 < 1.2, though the delay is 7.9 minutes.
    expect(trafficLevel(47.9, 40)).toBe('light');
  });

  it('is light just below the moderate delay', () => {
    // 3.9 minutes slower, though 1.39 times as long.
    expect(trafficLevel(13.9, 10)).toBe('light');
  });

  it('is heavy at exactly 1.5 times and 10 minutes slower', () => {
    // 30 / 20 = 1.5, 30 - 20 = 10.
    expect(trafficLevel(30, 20)).toBe('heavy');
  });

  it('is moderate just below the heavy ratio', () => {
    // 59.9 / 40 < 1.5, though the delay is 19.9 minutes.
    expect(trafficLevel(59.9, 40)).toBe('moderate');
  });

  it('is moderate just below the heavy delay', () => {
    // 9.9 minutes slower, though twice as long.
    expect(trafficLevel(19.8, 9.9)).toBe('moderate');
  });

  it('needs both the ratio and the delay', () => {
    // Twice as long but only 3 minutes slower: a short trip.
    expect(trafficLevel(6, 3)).toBe('light');
    // 15 minutes slower but only 1.1 times as long: a long trip.
    expect(trafficLevel(165, 150)).toBe('light');
    // Ratio 1.5 but delay 5: moderate, not heavy.
    expect(trafficLevel(15, 10)).toBe('moderate');
  });

  it('grades whole-second TomTom times exactly on a threshold upward', () => {
    // 240 s slower, 1.91 times: 4 minutes exactly, so moderate.
    expect(trafficLevel(503 / 60, 263 / 60)).toBe('moderate');
    // 1.2 times exactly (1080 s / 900 s), 3 minutes slower: light.
    expect(trafficLevel(1080 / 60, 900 / 60)).toBe('light');
    // 1.5 times exactly and 10 minutes slower, from whole seconds.
    expect(trafficLevel(1800 / 60, 1200 / 60)).toBe('heavy');
    // 1.2 times exactly and 4 minutes slower: 1440 s / 1200 s.
    expect(trafficLevel(1440 / 60, 1200 / 60)).toBe('moderate');
  });

  it('grades every whole-second pair the same as exact integer math', () => {
    for (let free = 60; free <= 3600; free += 37) {
      for (let live = free; live <= free * 2; live += 11) {
        const exact =
          2 * live >= 3 * free && live - free >= 600
            ? 'heavy'
            : 5 * live >= 6 * free && live - free >= 240
            ? 'moderate'
            : 'light';
        expect(trafficLevel(live / 60, free / 60)).toBe(exact);
      }
    }
  });
});

describe('trafficReading', () => {
  it('reads the level and keeps the figures, time and source', () => {
    expect(trafficReading(30, 20, CHECKED_AT, 'tomtom')).toEqual({
      level: 'heavy',
      liveMinutes: 30,
      freeFlowMinutes: 20,
      checkedAt: '2026-10-21T15:00:00.000Z',
      source: 'tomtom',
    });
    expect(trafficReading(24, 20, CHECKED_AT, 'fixture')).toEqual({
      level: 'moderate',
      liveMinutes: 24,
      freeFlowMinutes: 20,
      checkedAt: '2026-10-21T15:00:00.000Z',
      source: 'fixture',
    });
  });

  it.each([
    ['zero live time', 0, 20],
    ['zero free-flow time', 20, 0],
    ['a negative live time', -5, 20],
    ['a negative free-flow time', 20, -5],
    ['a live time that is not a number', NaN, 20],
    ['a free-flow time that is not a number', 20, NaN],
    ['an infinite live time', Infinity, 20],
    ['an infinite free-flow time', 20, Infinity],
  ])('is null for %s', (_name, live, freeFlow) => {
    expect(trafficReading(live, freeFlow, CHECKED_AT, 'tomtom')).toBeNull();
  });

  it('is null for an invalid time', () => {
    expect(trafficReading(30, 20, new Date(NaN), 'tomtom')).toBeNull();
  });
});
