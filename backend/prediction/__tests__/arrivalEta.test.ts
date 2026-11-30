/**
 * Someone asks in the morning to arrive somewhere later that day. When the
 * time to leave comes up, is the ETA the app shows right?
 *
 * A simulated day stands in for the road: how long the drive usually takes at
 * each time, and how much slower or faster it is today. The real TomTom client
 * and traffic provider read it through a fake HTTP layer, and the clock is
 * stepped forward as the app would refresh. "Right" means the ETA is close to
 * departure time plus how long the drive really takes in that simulated day.
 *
 * This checks the app's own arithmetic, caching and interpolation. It cannot
 * show how close TomTom's figures are to the real road.
 */
import { addMinutes, minutesBetween } from '../../util/time';
import { FetchLike } from '../../util/http';
import { localTime } from '../calendar';
import { getVerdict } from '../index';
import { PredictionProviders } from '../predict';
import { TomTomClient } from '../providers/routing/tomtom';
import { TomTomTraffic } from '../providers/routing/tomtomTraffic';
import { DEFAULT_PREFERENCES, Route, Verdict } from '../types';

/** How far the ETA may be from the real arrival. */
const TOLERANCE_MINUTES = 3;
/**
 * How often the app refreshes: REFRESH_MS in src/hooks/useVerdict.ts. Not
 * imported, which would pull React Native into the backend's type check.
 */
const REFRESH_MINUTES = 5;

const ROUTE: Route = {
  origin: { lat: 38.2494, lng: -122.04 },
  destination: { lat: 38.5612, lng: -121.424 },
};

/** A time on Wednesday 2026-10-21, an ordinary day, in Pacific daylight time. */
const at = (clock: string) =>
  new Date(`2026-10-21T${clock.padStart(5, '0')}:00-07:00`);

/**
 * [hour on the local clock, usual drive minutes], joined by straight lines.
 * Some corners sit between the hours TomTom is asked about, so interpolating
 * between those hours has something to get wrong.
 */
const USUAL: Array<[number, number]> = [
  [0, 50],
  [6, 55],
  [7.5, 72],
  [9, 58],
  [12, 55],
  [15, 62],
  [17.25, 75],
  [19, 58],
  [24, 50],
];

function usualDrive(when: Date): number {
  const hour = localTime(when).minuteOfDay / 60;
  const after = Math.max(
    1,
    USUAL.findIndex(([h]) => h >= hour),
  );
  const [h1, d1] = USUAL[after - 1];
  const [h2, d2] = USUAL[after];
  return d1 + ((d2 - d1) * (hour - h1)) / (h2 - h1);
}

/** How many minutes slower (or, if negative, faster) the road is today. */
type Today = (when: Date) => number;

const ordinary: Today = () => 0;
const between =
  (from: string, to: string, minutes: number): Today =>
  when =>
    when >= at(from) && when < at(to) ? minutes : 0;

/** The drive time really experienced by someone leaving at `when`. */
const realDrive = (when: Date, today: Today) => usualDrive(when) + today(when);
const realArrival = (when: Date, today: Today) =>
  addMinutes(when, realDrive(when, today));

/**
 * The app's traffic stack over the simulated day. Like TomTom, a request for a
 * later departure answers from history alone, and a request without one
 * reports the road as it is now alongside what is usual for now.
 */
function simulate(today: Today, startAt: Date) {
  const clock = { now: startAt };
  const nowMs = () => clock.now.getTime();

  const fetchFn: FetchLike = async raw => {
    const url = new URL(raw);
    const reply = (body: unknown) => ({
      ok: true,
      status: 200,
      json: async () => body,
    });
    if (!url.pathname.includes('calculateRoute')) {
      return reply({ incidents: [] });
    }
    const departAt = url.searchParams.get('departAt');
    const when = departAt ? new Date(departAt) : clock.now;
    const travel = departAt ? usualDrive(when) : realDrive(when, today);
    return reply({
      routes: [
        {
          summary: {
            lengthInMeters: 69000,
            travelTimeInSeconds: Math.round(travel * 60),
            noTrafficTravelTimeInSeconds: 50 * 60,
            historicTrafficTravelTimeInSeconds: Math.round(
              usualDrive(when) * 60,
            ),
          },
          legs: [
            {
              points: [ROUTE.origin, ROUTE.destination].map(p => ({
                latitude: p.lat,
                longitude: p.lng,
              })),
            },
          ],
        },
      ],
    });
  };

  const client = new TomTomClient('test-key', fetchFn, {
    minIntervalMs: 0,
    now: nowMs,
  });
  const tomtom = new TomTomTraffic(client, { now: nowMs });
  const providers: PredictionProviders = { baseline: tomtom, live: tomtom };

  /** What POST /verdict answers at the current time, for an arrive-by trip. */
  const ask = async (arriveBy: Date): Promise<Verdict> =>
    (
      await getVerdict(
        {
          route: ROUTE,
          now: clock.now,
          preferences: {
            ...DEFAULT_PREFERENCES,
            goal: 'arrive_by',
            arriveBy,
          },
        },
        providers,
      )
    ).verdict;

  return { clock, ask };
}

/**
 * Asks at `askedAt`, confirms the recommended departure, then refreshes as
 * often as the app does until that departure comes up. Like useFollowTraffic,
 * the confirmed departure moves with each new recommendation, except when the
 * answer is that there is no rush.
 */
async function followUntilDeparture(
  askedAt: Date,
  arriveBy: Date,
  today: Today = ordinary,
) {
  const { clock, ask } = simulate(today, askedAt);
  const planned = await ask(arriveBy);
  let verdict = planned;
  let departure = planned.recommended;
  let refreshAt = addMinutes(askedAt, REFRESH_MINUTES);

  while (departure.departAt > clock.now) {
    // The reminder can fire between refreshes; opening the app then asks again.
    const next = Math.min(refreshAt.getTime(), departure.departAt.getTime());
    clock.now = new Date(next);
    refreshAt = addMinutes(clock.now, REFRESH_MINUTES);
    verdict = await ask(arriveBy);
    if (verdict.action !== 'no_rush') {
      departure = verdict.recommended;
    }
    if (clock.now >= arriveBy) {
      throw new Error('The time to leave never came up.');
    }
  }

  return {
    planned,
    /** The answer on screen when the user leaves. */
    atDeparture: verdict,
    leftAt: clock.now,
    eta: verdict.leaveNow.arriveAt,
    arrivedAt: realArrival(clock.now, today),
  };
}

/** Minutes the ETA is off: positive when the user arrives after it. */
const etaError = (trip: { eta: Date; arrivedAt: Date }) =>
  minutesBetween(trip.eta, trip.arrivedAt);

describe('ETA when the time to leave comes up', () => {
  describe('on an ordinary day', () => {
    const expectAccurate = async (askedAt: string, arriveBy: string) => {
      const trip = await followUntilDeparture(at(askedAt), at(arriveBy));

      // The departure really was planned ahead, not an immediate "go".
      expect(
        minutesBetween(at(askedAt), trip.planned.recommended.departAt),
      ).toBeGreaterThan(30);
      expect(Math.abs(etaError(trip))).toBeLessThanOrEqual(TOLERANCE_MINUTES);
      expect(trip.arrivedAt.getTime()).toBeLessThanOrEqual(
        at(arriveBy).getTime(),
      );
    };

    it.each([
      ['07:00', '12:00'],
      ['08:00', '15:30'],
      ['07:00', '17:30'],
      ['09:00', '18:15'],
      ['12:00', '21:00'],
    ])(
      'asked at %s to arrive by %s: the ETA is accurate and on time',
      expectAccurate,
    );

    // TomTom is asked about whole hours, and a straight line between them runs
    // about 5 minutes under the real drive at this 7:30 peak. Leaving now uses
    // the live drive time instead.
    it('asked at 06:00 to arrive by 09:00: the ETA holds at a peak between hours', () =>
      expectAccurate('06:00', '09:00'));

    it('gave an accurate estimate for the planned departure in the morning', async () => {
      const { ask } = simulate(ordinary, at('07:00'));
      const { recommended } = await ask(at('17:30'));

      const real = realArrival(recommended.departAt, ordinary);
      expect(
        Math.abs(minutesBetween(recommended.arriveAt, real)),
      ).toBeLessThanOrEqual(TOLERANCE_MINUTES);
    });

    it('is exact to the shown departure: ETA is departure plus drive time', async () => {
      const trip = await followUntilDeparture(at('07:00'), at('17:30'));
      const { departAt, arriveAt, driveMinutes } = trip.atDeparture.leaveNow;

      expect(departAt).toEqual(trip.leftAt);
      expect(arriveAt).toEqual(addMinutes(departAt, driveMinutes));
    });
  });

  describe('when today is slower than usual', () => {
    it('picks up an afternoon slowdown the morning plan could not know about', async () => {
      const today = between('13:00', '22:00', 20);
      const trip = await followUntilDeparture(at('07:00'), at('17:30'), today);

      // The morning estimate for its departure is now well off...
      const { recommended } = trip.planned;
      expect(
        minutesBetween(
          recommended.arriveAt,
          realArrival(recommended.departAt, today),
        ),
      ).toBeGreaterThanOrEqual(15);
      // ...but the departure moved earlier and its ETA holds.
      expect(trip.leftAt.getTime()).toBeLessThan(
        recommended.departAt.getTime(),
      );
      expect(Math.abs(etaError(trip))).toBeLessThanOrEqual(TOLERANCE_MINUTES);
      expect(trip.arrivedAt.getTime()).toBeLessThanOrEqual(
        at('17:30').getTime(),
      );
    });

    it('includes a slowdown that starts shortly before departure', async () => {
      const usualTrip = await followUntilDeparture(at('07:00'), at('17:30'));
      // Begins 10 minutes before the usual departure, after hours of calm.
      const from = addMinutes(usualTrip.leftAt, -10);
      const today: Today = when => (when >= from ? 12 : 0);

      const trip = await followUntilDeparture(at('07:00'), at('17:30'), today);

      expect(Math.abs(etaError(trip))).toBeLessThanOrEqual(TOLERANCE_MINUTES);
    });

    it('says how late the user will be when the deadline can no longer be met', async () => {
      // A closure-sized delay appears after the plan was made.
      const today = between('15:00', '22:00', 90);
      const trip = await followUntilDeparture(at('07:00'), at('17:30'), today);

      expect(Math.abs(etaError(trip))).toBeLessThanOrEqual(TOLERANCE_MINUTES);
      expect(trip.atDeparture.lateByMinutes).toBe(
        minutesBetween(at('17:30'), trip.eta),
      );
    });
  });

  describe('when today is faster than usual', () => {
    it('shows the shorter drive when the time to leave comes up', async () => {
      const today = between('13:00', '22:00', -10);
      const trip = await followUntilDeparture(at('07:00'), at('17:30'), today);

      expect(Math.abs(etaError(trip))).toBeLessThanOrEqual(TOLERANCE_MINUTES);
      expect(trip.atDeparture.leaveNow.driveMinutes).toBeLessThan(
        Math.round(usualDrive(trip.leftAt)),
      );
    });
  });
});
