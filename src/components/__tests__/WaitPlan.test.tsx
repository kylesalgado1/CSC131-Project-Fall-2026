import ReactTestRenderer, { act } from 'react-test-renderer';
import { Place, Verdict } from '../../api/types';
import { sampleResponse } from '../../samples';
import { allText, hasText, press } from '../../testing';
import { WaitPlan } from '../WaitPlan';

const NOW = new Date('2026-10-21T14:00:00Z'); // 7:00 AM Pacific
const here = { lat: 38.5593, lng: -121.4237 };

const cafe = (id: string, name: string, lat: number): Place => ({
  id,
  name,
  address: `${id} J St`,
  lat,
  lng: -121.4237,
});

/** A place this many miles north of the phone. */
const miles = (id: string, name: string, away: number): Place =>
  cafe(id, name, here.lat + away / 69);

/** A stand-in backend. A function answers each search by its text. */
function backend(answer: Place[] | Error | ((q: string) => Place[] | Error)) {
  const fetchFn = jest.fn(async (raw: string) => {
    const q = new URL(raw).searchParams.get('q')!;
    const places = typeof answer === 'function' ? answer(q) : answer;
    if (places instanceof Error) {
      throw places;
    }
    return {
      ok: true,
      status: 200,
      json: async () => ({ places }),
    } as Response;
  });
  return fetchFn as unknown as typeof fetch & jest.Mock;
}

async function render(
  kind: 'wait' | 'leave_now' | 'late',
  extra: Partial<Parameters<typeof WaitPlan>[0]> = {},
) {
  const fetchFn = extra.fetchFn ?? backend([cafe('a', 'Starbucks', 38.5601)]);
  const openUrl = jest.fn(async (_url: string) => undefined);
  let renderer!: ReactTestRenderer.ReactTestRenderer;
  await act(async () => {
    renderer = ReactTestRenderer.create(
      <WaitPlan
        verdict={sampleResponse(kind, NOW).verdict}
        baseUrl="http://h:3000"
        located={here}
        openUrl={openUrl}
        {...extra}
        fetchFn={fetchFn}
      />,
    );
  });
  return {
    root: renderer.root,
    renderer,
    fetchFn: fetchFn as unknown as jest.Mock,
    openUrl,
  };
}

beforeEach(() => jest.useFakeTimers().setSystemTime(NOW));
afterEach(() => jest.useRealTimers());

describe('WaitPlan', () => {
  it('offers places nearby while waiting', async () => {
    const { root } = await render('wait');
    const text = allText(root);
    expect(text).toContain('While you wait');
    expect(text).toContain('Places near you');
    expect(text).toContain('Starbucks');
  });

  it('is not shown for any answer but wait', async () => {
    for (const kind of ['leave_now', 'late'] as const) {
      const { renderer, fetchFn } = await render(kind);
      expect(renderer.toJSON()).toBeNull();
      expect(fetchFn).not.toHaveBeenCalled();
    }
  });

  describe('places', () => {
    const byKind = (q: string) =>
      ({
        cafe: [miles('c1', 'Far Cafe', 3), miles('c2', 'Near Cafe', 0.2)],
        restaurant: [
          miles('f1', 'Pizza', 0.5),
          miles('f2', 'Distant Diner', 40),
        ],
        park: [miles('p1', 'Tahoe Park', 1.3), miles('p2', 'Oki Park', 1.8)],
        bookstore: [miles('b1', 'Hornet Bookstore', 0.1)],
      }[q] ?? []);

    it('searches every kind of place near the phone', async () => {
      const { fetchFn } = await render('wait', { fetchFn: backend(byKind) });
      expect(fetchFn).toHaveBeenCalledTimes(10);
      const urls = fetchFn.mock.calls.map(call => new URL(call[0]));
      expect(urls.map(url => url.searchParams.get('q')).sort()).toEqual([
        'bookstore',
        'cafe',
        'event venue',
        'gym',
        'library',
        'mexican food',
        'park',
        'restaurant',
        'sushi',
        'thai',
      ]);
      for (const url of urls) {
        expect(url.pathname).toBe('/places');
        expect(url.searchParams.get('lat')).toBe(String(here.lat));
        expect(url.searchParams.get('lng')).toBe(String(here.lng));
      }
    });

    it('shows only the three closest, nearest first', async () => {
      const { root } = await render('wait', { fetchFn: backend(byKind) });
      const names = allText(root).filter(t =>
        [
          'Hornet Bookstore',
          'Near Cafe',
          'Pizza',
          'Tahoe Park',
          'Far Cafe',
        ].includes(t),
      );
      expect(names).toEqual(['Hornet Bookstore', 'Near Cafe', 'Pizza']);
      expect(hasText(root, 'Bookstore · 0.1 mi')).toBe(true);
      expect(hasText(root, 'Cafe · 0.2 mi')).toBe(true);
      expect(hasText(root, 'Food · 0.5 mi')).toBe(true);
    });

    it('leaves out places too far away to wait at', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(q =>
          q === 'restaurant' ? [miles('x', 'Distant Diner', 40)] : [],
        ),
      });
      expect(allText(root)).not.toContain('Distant Diner');
      expect(hasText(root, 'Nothing found within 5 miles.')).toBe(true);
    });

    it('lists a place found by two searches once', async () => {
      const { root } = await render('wait', {
        fetchFn: backend([miles('same', 'Campus Cafe', 0.1)]),
      });
      expect(allText(root).filter(t => t === 'Campus Cafe')).toHaveLength(1);
    });

    it('narrows to one kind when a chip is tapped, and back to all', async () => {
      const { root } = await render('wait', { fetchFn: backend(byKind) });
      expect(allText(root)).toEqual(
        expect.arrayContaining([
          'All',
          'Cafes',
          'Food',
          'Parks',
          'Bookstores',
          'Study',
          'Fitness',
          'Events',
        ]),
      );

      press(root, 'Parks');
      const parks = allText(root).filter(t => t.endsWith('Park'));
      expect(parks).toEqual(['Tahoe Park', 'Oki Park']);
      expect(allText(root)).not.toContain('Near Cafe');

      press(root, 'Cafes');
      expect(allText(root)).toEqual(
        expect.arrayContaining(['Near Cafe', 'Far Cafe']),
      );

      press(root, 'All');
      expect(allText(root)).toContain('Hornet Bookstore');
    });

    it('keeps multi-category results available without duplicates in All', async () => {
      const common = miles('shared', 'Campus Learning Center', 0.1);
      const options: Record<string, Place[]> = {
        bookstore: [common],
        library: [common],
        gym: [miles('gym', 'Campus Fitness Center', 0.2)],
        'event venue': [miles('event', 'University Event Center', 0.3)],
      };
      const { root } = await render('wait', {
        fetchFn: backend(q => options[q] ?? []),
      });
      expect(allText(root).filter(text => text === common.name)).toHaveLength(
        1,
      );

      press(root, 'Study');
      expect(allText(root)).toContain(common.name);
      expect(allText(root)).not.toContain('Campus Fitness Center');

      press(root, 'Fitness');
      expect(allText(root)).toContain('Campus Fitness Center');
      expect(allText(root)).not.toContain(common.name);

      press(root, 'Events');
      expect(allText(root)).toContain('University Event Center');
      expect(allText(root)).not.toContain('Campus Fitness Center');
    });

    it('says so when a kind has nothing nearby', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(q =>
          q === 'cafe' ? [miles('c', 'Only Cafe', 1)] : [],
        ),
      });
      press(root, 'Parks');
      expect(hasText(root, 'No parks within 5 miles.')).toBe(true);
    });

    it('still shows what it found when one search fails', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(q => (q === 'park' ? new Error('boom') : byKind(q))),
      });
      expect(allText(root)).toContain('Near Cafe');
      expect(hasText(root, 'Could not look for places.')).toBe(false);
    });

    it('skips suggestions when the trip has no origin to use', async () => {
      const { renderer, fetchFn } = await render('wait', {
        located: undefined,
      });
      expect(renderer.toJSON()).toBeNull();
      expect(fetchFn).not.toHaveBeenCalled();
    });

    it('does not look again when the advice refreshes', async () => {
      const { renderer, fetchFn } = await render('wait');
      await act(async () => {
        renderer.update(
          <WaitPlan
            verdict={sampleResponse('wait', NOW).verdict}
            baseUrl="http://h:3000"
            located={here}
            fetchFn={fetchFn}
          />,
        );
      });
      expect(fetchFn).toHaveBeenCalledTimes(10);
    });

    it('explains a failed search', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(new Error('boom')),
      });
      expect(hasText(root, 'Could not look for places.')).toBe(true);
    });

    it('opens directions in Maps when one is tapped', async () => {
      const { root, openUrl } = await render('wait');
      press(root, 'Starbucks');
      expect(openUrl).toHaveBeenCalledTimes(1);
      expect(openUrl.mock.calls[0][0]).toContain('38.5601');
      expect(openUrl.mock.calls[0][0]).toContain('Starbucks');
    });

    it('says when Maps cannot be opened', async () => {
      const { root } = await render('wait', {
        openUrl: jest.fn(async () => {
          throw new Error('no maps');
        }),
      });
      await act(async () => {
        press(root, 'Starbucks');
      });
      expect(hasText(root, 'Could not open Maps.')).toBe(true);
    });
  });

  describe('fitting the wait', () => {
    // The sample's departure is 60 minutes after NOW.
    const leaveIn = (minutes: number) =>
      new Date(NOW.getTime() + minutes * 60_000).toISOString();
    const around = (q: string) =>
      ({
        cafe: [miles('c', 'Corner Cafe', 0.2)],
        restaurant: [miles('f', 'Slow Diner', 0.3)],
        park: [miles('p', 'Far Park', 3)],
        gym: [miles('g', 'Big Gym', 0.2)],
      }[q] ?? []);

    it('leaves out places there is not time to visit', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(around),
        confirmedAt: leaveIn(30),
        now: NOW,
      });
      expect(allText(root)).toContain('Corner Cafe');
      // A gym and a meal need longer; the park is too far to get back from.
      for (const name of ['Slow Diner', 'Big Gym', 'Far Park']) {
        expect(allText(root)).not.toContain(name);
      }
      expect(hasText(root, 'You need to leave in 30 min.')).toBe(true);
    });

    it('says how to get there and how long that leaves', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(around),
        now: NOW,
      });
      // 60 minutes, less 6 each way and 5 to spare.
      expect(hasText(root, 'Cafe · 0.2 mi · 6 min walk')).toBe(true);
      expect(hasText(root, 'about 43 min there')).toBe(true);
      press(root, 'Parks');
      expect(hasText(root, 'Park · 3.0 mi · 15 min drive')).toBe(true);
    });

    it('opens driving directions to a place to drive to', async () => {
      const { root, openUrl } = await render('wait', {
        fetchFn: backend(around),
        now: NOW,
      });
      press(root, 'Parks');
      await act(async () => {
        press(root, 'Far Park');
      });
      expect(openUrl.mock.calls[0][0]).toContain('dirflg=d');
    });

    it('says when nothing of a kind leaves enough time', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(around),
        confirmedAt: leaveIn(30),
        now: NOW,
      });
      press(root, 'Fitness');
      expect(hasText(root, 'No gyms nearby leave enough time')).toBe(true);
    });

    it('does not search when there is no time to go anywhere', async () => {
      const { root, fetchFn } = await render('wait', {
        confirmedAt: leaveIn(10),
        now: NOW,
      });
      expect(hasText(root, 'not enough time to go anywhere')).toBe(true);
      expect(fetchFn).not.toHaveBeenCalled();
    });

    it('drops places as the departure gets closer, without searching again', async () => {
      const fetchFn = backend(around);
      const { renderer, root } = await render('wait', { fetchFn, now: NOW });
      press(root, 'Fitness');
      expect(allText(root)).toContain('Big Gym');
      await act(async () => {
        renderer.update(
          <WaitPlan
            verdict={sampleResponse('wait', NOW).verdict}
            baseUrl="http://h:3000"
            located={here}
            now={new Date(NOW.getTime() + 20 * 60_000)}
            fetchFn={fetchFn}
          />,
        );
      });
      expect(allText(root)).not.toContain('Big Gym');
      expect(fetchFn).toHaveBeenCalledTimes(10);
    });

    it('is gone once the time to leave has come', async () => {
      const { renderer } = await render('wait', {
        confirmedAt: leaveIn(0),
        now: NOW,
      });
      expect(renderer.toJSON()).toBeNull();
    });
  });

  describe('local businesses', () => {
    const shop = (id: string, name: string, away: number, local: boolean) => ({
      ...miles(id, name, away),
      local,
    });
    const mixed = (q: string) =>
      ({
        cafe: [
          shop('s', 'Chain Coffee', 0.1, false),
          shop('c', 'Corner Cup', 0.3, true),
          shop('d', 'Distant Roasters', 2, true),
        ],
        park: [shop('p', 'City Park', 0.2, true)],
      }[q] ?? []);
    const names = (root: ReactTestRenderer.ReactTestInstance) =>
      allText(root).filter(t =>
        [
          'Chain Coffee',
          'Corner Cup',
          'Distant Roasters',
          'City Park',
        ].includes(t),
      );

    it('marks them, and lists one ahead of a slightly closer chain', async () => {
      const { root } = await render('wait', { fetchFn: backend(mixed) });
      press(root, 'Cafes');
      expect(names(root)).toEqual([
        'Corner Cup',
        'Chain Coffee',
        'Distant Roasters',
      ]);
      expect(hasText(root, 'Local · Cafe · 0.3 mi')).toBe(true);
      expect(hasText(root, 'Local · Cafe · 0.1 mi')).toBe(false);
    });

    it('shows only them under Local, leaving out places that are not businesses', async () => {
      const { root } = await render('wait', { fetchFn: backend(mixed) });
      press(root, 'Local');
      expect(names(root)).toEqual(['Corner Cup', 'Distant Roasters']);
      expect(hasText(root, 'Local · Park')).toBe(false);
    });

    it('keeps to places there is time for', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(mixed),
        confirmedAt: new Date(NOW.getTime() + 35 * 60_000).toISOString(),
        now: NOW,
      });
      press(root, 'Local');
      expect(names(root)).toEqual(['Corner Cup']);
    });

    it('has no Local choice when the server says nothing about it', async () => {
      const { root } = await render('wait');
      expect(allText(root)).not.toContain('Local');
    });
  });

  describe('more than one search for food', () => {
    it('offers what any of them finds under Food', async () => {
      const { root } = await render('wait', {
        fetchFn: backend(q =>
          q === 'thai' ? [miles('t', 'Thai House', 0.4)] : [],
        ),
      });
      press(root, 'Food');
      expect(allText(root)).toContain('Thai House');
      expect(hasText(root, 'Food · 0.4 mi')).toBe(true);
    });
  });

  describe('the same place found twice', () => {
    const found = (second: Place) =>
      backend(q =>
        q === 'cafe'
          ? [{ ...miles('a', 'Round Table', 0.1), local: true }, second]
          : [],
      );

    it('is listed once, even under a longer name', async () => {
      const { root } = await render('wait', {
        fetchFn: found(miles('b', 'Round Table J Street', 0.4)),
      });
      expect(allText(root)).toContain('Round Table');
      expect(allText(root)).not.toContain('Round Table J Street');
    });

    it('is not local when either copy says so', async () => {
      const { root } = await render('wait', {
        fetchFn: found({ ...miles('b', 'Round Table', 0.3), local: false }),
      });
      expect(hasText(root, 'Local · Cafe')).toBe(false);
    });

    it('keeps two with one name that are far apart', async () => {
      const { root } = await render('wait', {
        fetchFn: found(miles('b', 'Round Table', 2)),
      });
      expect(allText(root).filter(t => t === 'Round Table')).toHaveLength(2);
    });
  });

  it('offers places when there is no need to leave yet', async () => {
    const base = sampleResponse('wait', NOW).verdict;
    const noRush: Verdict = {
      ...base,
      action: 'no_rush',
      waitMinutes: 0,
      recommended: base.leaveNow,
    };
    const { root, fetchFn } = await render('wait', { verdict: noRush });
    expect(allText(root)).toContain('Places near you');
    expect(fetchFn).toHaveBeenCalled();
  });

  it('offers places while waiting for an earliest departure that is not yet', async () => {
    const leave = sampleResponse('leave_now', NOW).verdict;
    const earliest = {
      ...leave.leaveNow,
      departAt: new Date(NOW.getTime() + 120 * 60_000).toISOString(),
      arriveAt: new Date(NOW.getTime() + 190 * 60_000).toISOString(),
    };
    const { root } = await render('wait', {
      verdict: { ...leave, leaveNow: earliest, recommended: earliest },
    });
    expect(allText(root)).toContain('While you wait');
  });
});
