import { sampleResponse } from '../../samples';
import {
  closest,
  planKind,
  distanceMiles,
  formatDistance,
  leaveTime,
  timeThere,
  travelTo,
  mapsUrl,
  minutesUntil,
  reminderTime,
} from '../waitPlan';

const NOW = new Date('2026-10-21T14:00:00Z');
const at = (minutes: number, extraSeconds = 0) =>
  new Date(NOW.getTime() + minutes * 60_000 + extraSeconds * 1000);

describe('minutesUntil', () => {
  it('rounds a part minute up, so it never reads 0 min early', () => {
    expect(minutesUntil(at(0, 20), NOW)).toBe(1);
    expect(minutesUntil(at(45), NOW)).toBe(45);
  });
});

describe('what the answer leaves to spend', () => {
  const verdict = sampleResponse('wait', NOW).verdict;

  it('is a wait for a set departure', () => {
    for (const action of ['wait', 'leave_later'] as const) {
      const v = { ...verdict, action };
      expect(planKind(v)).toBe('wait');
    }
  });

  it('is a window for "no need to leave yet", ending at the latest departure', () => {
    const v = {
      ...verdict,
      action: 'no_rush' as const,
      deadline: {
        arriveBy: 'D',
        marginMinutes: 60,
        latestDeparture: undefined,
      },
    };
    expect(planKind(v)).toBe('window');
  });

  it('is a window even when the deadline is too far off', () => {
    const v = { ...verdict, action: 'no_rush' as const };
    expect(planKind(v)).toBe('window');
  });

  it('is nothing for leaving now', () => {
    const v = { ...verdict, action: 'leave_now' as const };
    expect(planKind(v)).toBeUndefined();
  });

  it('is a wait for leaving at an earliest time that is not yet', () => {
    const v = {
      ...verdict,
      action: 'leave_now' as const,
      generatedAt: NOW.toISOString(),
      leaveNow: { ...verdict.leaveNow, departAt: at(120).toISOString() },
      recommended: { ...verdict.leaveNow, departAt: at(120).toISOString() },
    };
    expect(planKind(v)).toBe('wait');
  });
});

describe('reminderTime', () => {
  it('is ten minutes before the departure', () => {
    expect(reminderTime(at(60), NOW)).toEqual(at(50));
  });

  it('falls back to a few seconds from now when that moment has passed', () => {
    expect(reminderTime(at(2), NOW)).toEqual(at(0, 5));
  });

  it('is undefined once the departure has passed', () => {
    expect(reminderTime(at(0), NOW)).toBeUndefined();
    expect(reminderTime(at(-5), NOW)).toBeUndefined();
  });

  it('takes a different lead', () => {
    expect(reminderTime(at(60), NOW, 15)).toEqual(at(45));
  });
});

describe('distance', () => {
  it('measures straight-line miles', () => {
    const sacState = { lat: 38.5593, lng: -121.4237 };
    const starbucks = { lat: 38.5601, lng: -121.4229 };
    expect(distanceMiles(sacState, sacState)).toBe(0);
    expect(distanceMiles(sacState, starbucks)).toBeGreaterThan(0.05);
    expect(distanceMiles(sacState, starbucks)).toBeLessThan(0.15);
    // One degree of latitude is about 69 miles.
    expect(
      distanceMiles({ lat: 38, lng: -121 }, { lat: 39, lng: -121 }),
    ).toBeCloseTo(69, 0);
  });

  it('shows feet up close and miles further out', () => {
    expect(formatDistance(0.05)).toBe('250 ft');
    expect(formatDistance(0.4)).toBe('0.4 mi');
    expect(formatDistance(2.46)).toBe('2.5 mi');
  });
});

describe('travelTo', () => {
  it('walks to a place close by', () => {
    expect(travelTo(0.2)).toEqual({ mode: 'walk', minutes: 6 });
  });

  it('never takes no time at all', () => {
    expect(travelTo(0)).toEqual({ mode: 'walk', minutes: 1 });
  });

  it('drives when the walk would be long, allowing for parking', () => {
    expect(travelTo(2)).toEqual({ mode: 'drive', minutes: 11 });
  });
});

describe('timeThere', () => {
  it('takes off the trip both ways and a few minutes to spare', () => {
    expect(timeThere(60, { mode: 'walk', minutes: 10 })).toBe(35);
  });
});

describe('leaveTime', () => {
  const verdict = sampleResponse('wait', NOW).verdict;
  const noRush = { ...verdict, action: 'no_rush' as const };

  it('is the recommended departure', () => {
    expect(leaveTime(verdict)).toBe(verdict.recommended.departAt);
  });

  it('is the confirmed departure when there is one', () => {
    expect(leaveTime(verdict, at(20).toISOString())).toBe(at(20).toISOString());
  });

  it('is the latest departure when there is no need to leave yet', () => {
    const latest = { ...verdict.leaveNow, departAt: at(200).toISOString() };
    const v = {
      ...noRush,
      deadline: { arriveBy: 'D', marginMinutes: 60, latestDeparture: latest },
    };
    expect(leaveTime(v)).toBe(latest.departAt);
  });

  it('is unknown when the deadline is too far off to plan', () => {
    expect(leaveTime(noRush)).toBeUndefined();
  });
});

describe('mapsUrl', () => {
  const place = { name: "Peet's & Co", lat: 38.5, lng: -121.4 };

  it('opens walking directions in Apple Maps on iOS', () => {
    expect(mapsUrl(place, 'ios')).toBe(
      "http://maps.apple.com/?daddr=38.5,-121.4&dirflg=w&q=Peet's%20%26%20Co",
    );
  });

  it('opens driving directions for a place to drive to', () => {
    expect(mapsUrl(place, 'ios', 'drive')).toContain('&dirflg=d&');
  });

  it('opens a geo link on Android', () => {
    expect(mapsUrl(place, 'android')).toBe(
      "geo:38.5,-121.4?q=38.5,-121.4(Peet's%20%26%20Co)",
    );
  });
});

describe('closest', () => {
  const spots = [
    { id: 1, category: 'cafe' },
    { id: 2, category: 'food' },
    { id: 3, category: 'cafe' },
    { id: 4, category: 'park' },
    { id: 5, category: 'cafe' },
  ];

  it('mixes the kinds, taking the closest of each, nearest first', () => {
    expect(closest(spots).map(s => s.id)).toEqual([1, 2, 4]);
  });

  it('fills up with more of a kind when there are too few kinds', () => {
    const two = spots.filter(s => s.category !== 'park');
    expect(closest(two).map(s => s.id)).toEqual([1, 2, 3]);
  });

  it('keeps the first three of one kind', () => {
    expect(closest(spots, 'cafe').map(s => s.id)).toEqual([1, 3, 5]);
    expect(closest(spots, 'park').map(s => s.id)).toEqual([4]);
    expect(closest(spots, 'books')).toEqual([]);
  });

  it('takes a different count', () => {
    expect(closest(spots, undefined, 1).map(s => s.id)).toEqual([1]);
  });
});
